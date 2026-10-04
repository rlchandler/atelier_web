defmodule Atelier.Web.Runner.RunnerAPITest do
  @moduledoc """
  The runner API as a runner meets it: who it lets in, what it records about
  who came, and the status codes the HTTP store turns back into answers.
  """

  use Atelier.Test.DataCase, async: false

  import Plug.Test
  import Plug.Conn

  alias Atelier.Web.RunnerAPI

  @key "runner-api-test-key-0123456789"
  @next "runner-api-next-key-0123456789"

  setup do
    previous = Application.get_env(:atelier, :runner_keys)
    Application.put_env(:atelier, :runner_keys, build_pool: @key, build_pool_next: @next)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:atelier, :runner_keys, previous),
        else: Application.delete_env(:atelier, :runner_keys)
    end)

    %{world: Atelier.Test.StoreWorld.build()}
  end

  defp call(method, path, body \\ nil, key \\ @key, headers \\ []) do
    conn =
      case body do
        nil ->
          conn(method, path)

        body when is_binary(body) ->
          conn(method, path, body)

        body ->
          conn(method, path, Jason.encode!(body))
          |> put_req_header("content-type", "application/json")
      end

    conn = if key, do: put_req_header(conn, "authorization", "Bearer " <> key), else: conn
    conn = Enum.reduce(headers, conn, fn {k, v}, c -> put_req_header(c, k, v) end)
    RunnerAPI.call(conn, RunnerAPI.init([]))
  end

  defp json(conn), do: Jason.decode!(conn.resp_body)

  describe "who gets in" do
    test "nobody, until a key is configured" do
      Application.put_env(:atelier, :runner_keys, [])
      assert call(:get, "/v1/describe").status == 404

      # A configured name with no value — an unset environment variable — is
      # not a key either.
      Application.put_env(:atelier, :runner_keys, build_pool: nil)
      assert call(:get, "/v1/describe").status == 404
    end

    test "not without a key, and not with the wrong one" do
      assert call(:get, "/v1/describe", nil, nil).status == 401
      assert call(:get, "/v1/describe", nil, "nope-nope-nope-nope-nope").status == 401
    end

    test "both keys during a rotation" do
      assert call(:get, "/v1/describe").status == 200
      assert call(:get, "/v1/describe", nil, @next).status == 200
    end

    test "says what it speaks" do
      assert %{"wire_format" => 1, "api" => 1} = call(:get, "/v1/describe") |> json()
    end
  end

  describe "what it records about who came" do
    test "the name of the key, on the run it recorded", %{world: w} do
      id = Ecto.UUID.generate()

      attrs = %{
        "subject" => "agent",
        "agent_id" => w.run_subject.id,
        "status" => "running",
        "request" => %{}
      }

      conn = call(:put, "/v1/runs/#{id}", %{"attrs" => attrs})
      assert conn.status == 200
      assert %{"run" => %{"runner" => "build_pool", "id" => ^id}} = json(conn)

      conn = call(:put, "/v1/runs/#{id}", %{"attrs" => attrs}, @next)
      assert %{"run" => %{"runner" => "build_pool_next", "id" => ^id}} = json(conn)
    end

    test "a body cannot write a field the schema does not have", %{world: w} do
      attrs = %{
        "subject" => "agent",
        "agent_id" => w.run_subject.id,
        "status" => "running",
        "request" => %{},
        "not_a_field" => "x",
        "rating" => 5
      }

      conn = call(:put, "/v1/runs/#{Ecto.UUID.generate()}", %{"attrs" => attrs})
      assert conn.status == 200
      # Ratings are review, not result; the run changeset does not cast them.
      assert json(conn)["run"]["rating"] == nil
    end
  end

  describe "the answers the HTTP store reads" do
    test "a definition carries an ETag, and asking with it is a 304", %{world: w} do
      conn = call(:get, "/v1/agents/#{w.agent_key}/definition")
      assert conn.status == 200
      [etag] = get_resp_header(conn, "etag")

      again =
        call(:get, "/v1/agents/#{w.agent_key}/definition", nil, @key, [{"if-none-match", etag}])

      assert again.status == 304
    end

    test "a pinned version is immutable", %{world: w} do
      conn = call(:get, "/v1/agents/#{w.agent_key}/versions/#{w.agent_version}")
      assert conn.status == 200
      assert [cache] = get_resp_header(conn, "cache-control")
      assert cache =~ "immutable"
    end

    test "a stale update is a 412, and an update without If-Match is refused", %{world: w} do
      {:ok, run} =
        Atelier.Store.Ecto.record_run(%{
          subject: "agent",
          agent_id: w.run_subject.id,
          status: "running",
          request: %{}
        })

      ok =
        call(:patch, "/v1/runs/#{run.id}", %{"attrs" => %{"error" => "a"}}, @key, [
          {"if-match", "#{run.lock_version}"}
        ])

      assert ok.status == 200

      stale =
        call(:patch, "/v1/runs/#{run.id}", %{"attrs" => %{"error" => "b"}}, @key, [
          {"if-match", "#{run.lock_version}"}
        ])

      assert stale.status == 412
      assert %{"error" => %{"code" => "stale"}} = json(stale)

      assert call(:patch, "/v1/runs/#{run.id}", %{"attrs" => %{"error" => "c"}}).status == 428
    end

    test "a second claim is a 409; a retried one is the first", %{world: w} do
      {:ok, version} = Atelier.Store.Ecto.composition_version(w.composition_version_id)
      {:ok, run} = Atelier.Engine.start(version, %{"topic" => "x"})
      claim = %{"id" => Ecto.UUID.generate(), "node_id" => "start", "predecessors" => []}

      first = call(:post, "/v1/runs/#{run.id}/claims", claim)
      assert first.status == 201
      assert json(first)["run"]["runner"] == "build_pool"

      retried = call(:post, "/v1/runs/#{run.id}/claims", claim)
      assert retried.status == 201
      assert json(retried)["run"]["id"] == json(first)["run"]["id"]

      other = call(:post, "/v1/runs/#{run.id}/claims", Map.put(claim, "id", Ecto.UUID.generate()))
      assert other.status == 409
    end

    test "a file over the limit is a 413, and is not kept" do
      previous = Application.get_env(:atelier, :max_file_bytes)
      Application.put_env(:atelier, :max_file_bytes, 10)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:atelier, :max_file_bytes, previous),
          else: Application.delete_env(:atelier, :max_file_bytes)
      end)

      trace = Ecto.UUID.generate()

      assert call(:put, "/v1/files?path=/w/big.tf&trace_id=#{trace}", String.duplicate("x", 11)).status ==
               413

      small = call(:put, "/v1/files?path=/w/small.tf&trace_id=#{trace}", "resource")
      assert small.status == 200
      assert %{"file" => %{"size" => 8, "path" => "/w/small.tf"}} = json(small)
      assert Atelier.Blobs.find("/w/small.tf", trace_id: trace).runner == "build_pool"
      refute Atelier.Blobs.find("/w/big.tf", trace_id: trace)
    end

    test "stream events posted without a socket are relayed to PubSub" do
      :ok = Atelier.Stream.subscribe("posted")

      events = [
        %{"stream" => "posted", "type" => "delta", "seq" => 0, "data" => %{"text" => "hi"}},
        %{"stream" => "posted", "type" => "nonsense"}
      ]

      conn = call(:post, "/v1/streams/events", %{"events" => events})
      assert %{"relayed" => 1, "refused" => 1} = json(conn)

      assert_receive {:atelier_stream, "posted",
                      %Atelier.Stream.Event{type: :delta, runner: "build_pool"}}
    end

    test "an unknown path is a 404 in the API's own shape" do
      assert %{"error" => %{"code" => "not_found"}} = call(:get, "/v1/nope") |> json()
    end
  end
end
