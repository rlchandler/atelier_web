defmodule Atelier.Web.RunnerAPI do
  @moduledoc """
  The runner API: what a runner with no database calls instead of one.

  A runner in a sandbox (`atelier_runner`, configured with
  `Atelier.Store.HTTP`) reads definitions, records runs, claims nodes, writes
  traces, uploads files and records suite results here. Every endpoint is a thin
  coat over `Atelier.Store.Ecto` — decode the request, call the store, encode
  the answer — so a runner across a network is held to exactly the decisions an
  in-process one is. The shapes are `Atelier.Store.Wire`'s.

  Mounted by the host, where it wants it:

      scope "/atelier" do
        atelier_runner_api "/api/runner"
      end

  ## Who may call it

  A bearer key from `config :atelier, runner_keys:` (`Atelier.RunnerKeys`), and
  nobody else. Fails closed: with no key configured, every path is a 404. The
  name of the key a request matched is recorded on what it writes.

  A runner key reads what is needed to run and writes what running produced.
  It cannot draft, publish, approve, author a case, approve a cassette, or read
  a trace — none of that is here.

  ## Endpoints

      GET   /v1/describe
      GET   /v1/agents/:key/definition                     ETag
      GET   /v1/agents/:key/versions/:n                    immutable
      GET   /v1/compositions/:key/nodes/:agent_key/definition
      GET   /v1/compositions/:key/active
      GET   /v1/composition_versions/:id                   ETag; immutable once published
      GET   /v1/runs/:id
      PUT   /v1/runs/:id                                   idempotent on the id
      PATCH /v1/runs/:id                                   If-Match: lock_version → 412
      POST  /v1/runs/:id/claims                            409 when taken
      GET   /v1/runs/:id/nodes
      GET   /v1/fixtures/:id
      GET   /v1/tools/contracts?names=a,b
      POST  /v1/traces/events                              idempotent on (trace, seq)
      GET   /v1/traces/:id/next_seq
      POST  /v1/traces/:id/drops
      GET   /v1/observability                              ETag
      POST  /v1/streams/events                             stream events, when there is no socket
      PUT   /v1/files?path=&trace_id=&run_id=              raw body; 413 over the limit
      GET   /v1/suites
      GET   /v1/suites/tools
      GET   /v1/suites/:kind/:id
      POST  /v1/test_runs                                  idempotent on the id

  Errors are `{"error": {"code", "message"}}`: 401 for no key, 404 for not
  there, 409 for taken, 412 for stale, 413 for too large, 422 for refused.

  Internal. The public API is `Atelier.Router`.
  """

  use Plug.Router

  alias Atelier.RunnerKeys
  alias Atelier.Schema.Run
  alias Atelier.Schema.TestRun
  alias Atelier.Store.Ecto, as: Store
  alias Atelier.Store.Wire
  alias Atelier.Web.StreamRelay

  plug(:serving)
  plug(:authenticate)

  plug(Plug.Parsers,
    parsers: [:json],
    pass: ["*/*"],
    json_decoder: Jason,
    length: 50_000_000
  )

  plug(:match)
  plug(:dispatch)

  ## The gate ----------------------------------------------------------------

  @doc false
  def serving(conn, _opts) do
    if RunnerKeys.serving?(),
      do: conn,
      else: conn |> error(404, "not_found", "not found") |> halt()
  end

  @doc false
  def authenticate(conn, _opts) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         {:ok, name} <- RunnerKeys.authenticate(String.trim(token)) do
      assign(conn, :atelier_runner, name)
    else
      _ -> conn |> error(401, "unauthorized", "a runner key is required") |> halt()
    end
  end

  ## What this is --------------------------------------------------------------

  get "/v1/describe" do
    send_json(conn, 200, %{
      "api" => 1,
      "wire_format" => Wire.version(),
      "atelier" => to_string(Application.spec(:atelier, :vsn) || "unknown")
    })
  end

  ## Definitions ---------------------------------------------------------------

  get "/v1/agents/:key/definition" do
    conn |> answer(Store.live_definition(key), &%{"definition" => Wire.encode(&1)}, cache: :etag)
  end

  get "/v1/agents/:key/versions/:version" do
    case Integer.parse(version) do
      {n, ""} ->
        answer(conn, Store.version_definition(key, n), &%{"definition" => Wire.encode(&1)},
          cache: :immutable
        )

      _ ->
        error(conn, 404, "not_found", "no version #{inspect(version)}")
    end
  end

  get "/v1/compositions/:key/nodes/:agent_key/definition" do
    answer(conn, Store.node_definition(key, agent_key), &%{"definition" => Wire.encode(&1)})
  end

  ## Compositions --------------------------------------------------------------

  get "/v1/compositions/:key/active" do
    answer(
      conn,
      Store.active_composition_version(key),
      &%{"composition_version" => Wire.encode(&1)}
    )
  end

  get "/v1/composition_versions/:id" do
    result = Store.composition_version(id)

    # A published version never changes; a draft can, so it is revalidated.
    cache =
      case result do
        {:ok, %{status: "draft"}} -> :etag
        _ -> :immutable
      end

    answer(conn, result, &%{"composition_version" => Wire.encode(&1)}, cache: cache)
  end

  ## Runs ----------------------------------------------------------------------

  get "/v1/runs/:id" do
    answer(conn, Store.get_run(id), &%{"run" => Wire.encode(&1)})
  end

  put "/v1/runs/:id" do
    attrs =
      Run
      |> Wire.attrs(conn.body_params["attrs"] || %{})
      |> Map.merge(%{id: id, runner: conn.assigns.atelier_runner})

    if uuid?(id),
      do: answer(conn, Store.record_run(attrs), &%{"run" => Wire.encode(&1)}),
      else: error(conn, 422, "invalid", "a run id is a UUID")
  end

  patch "/v1/runs/:id" do
    with {:ok, version} <- lock_version(conn) do
      attrs = Wire.attrs(Run, conn.body_params["attrs"] || %{})

      answer(
        conn,
        Store.update_run(%Run{id: id, lock_version: version}, attrs),
        &%{"run" => Wire.encode(&1)}
      )
    else
      :error ->
        error(conn, 428, "precondition_required", "an update needs If-Match: lock_version")
    end
  end

  post "/v1/runs/:id/claims" do
    claim =
      conn.body_params
      |> Wire.claim()
      |> Map.put(:runner, conn.assigns.atelier_runner)

    case Store.claim_node(%Run{id: id}, claim) do
      :taken -> error(conn, 409, "taken", "another driver holds this node")
      result -> answer(conn, result, &%{"run" => Wire.encode(&1)}, status: 201)
    end
  end

  get "/v1/runs/:id/nodes" do
    answer(conn, Store.node_runs(id), &%{"runs" => Wire.encode(&1)})
  end

  ## Inputs and the catalog ---------------------------------------------------

  get "/v1/fixtures/:id" do
    answer(conn, Store.get_fixture(id), &%{"fixture" => Wire.encode(&1)})
  end

  get "/v1/tools/contracts" do
    conn = fetch_query_params(conn)

    names =
      (conn.query_params["names"] || "")
      |> String.split(",", trim: true)

    answer(conn, Store.tool_contracts(names), &%{"contracts" => Wire.encode(&1)})
  end

  ## Traces --------------------------------------------------------------------

  post "/v1/traces/events" do
    events = conn.body_params |> Map.get("events", []) |> List.wrap() |> Enum.map(&Wire.event/1)
    answer(conn, Store.write_trace_events(events), &%{"written" => &1})
  end

  get "/v1/traces/:id/next_seq" do
    answer(conn, Store.next_trace_seq(id), &%{"seq" => &1})
  end

  post "/v1/traces/:id/drops" do
    case conn.body_params["count"] do
      count when is_integer(count) and count > 0 ->
        answer(conn, ok(Store.record_trace_drops(id, count)), fn _ -> %{"ok" => true} end)

      _ ->
        error(conn, 422, "invalid", "count is a positive integer")
    end
  end

  ## Streams -------------------------------------------------------------------

  # The fallback for a runner with no socket: the same batches, the same relay.
  post "/v1/streams/events" do
    result = StreamRelay.relay(conn.body_params["events"], conn.assigns.atelier_runner)
    send_json(conn, 200, %{"relayed" => result.relayed, "refused" => result.refused})
  end

  ## Switches ------------------------------------------------------------------

  get "/v1/observability" do
    answer(conn, Store.observability_overrides(), &%{"overrides" => Wire.encode(&1)},
      cache: :etag
    )
  end

  ## Files ---------------------------------------------------------------------

  put "/v1/files" do
    conn = fetch_query_params(conn)
    path = conn.query_params["path"]

    case path && read_upload(conn) do
      nil ->
        error(conn, 422, "invalid", "a file needs ?path=")

      {:ok, content, conn} ->
        meta = %{
          trace_id: conn.query_params["trace_id"],
          run_id: conn.query_params["run_id"],
          content_type: conn |> get_req_header("content-type") |> List.first(),
          runner: conn.assigns.atelier_runner
        }

        answer(conn, Store.put_file(path, content, meta), &%{"file" => Wire.encode(&1)})

      {:too_large, conn} ->
        error(conn, 413, "too_large", "over #{Atelier.Blobs.max_bytes()} bytes")
    end
  end

  ## Suites --------------------------------------------------------------------

  get "/v1/suites" do
    answer(conn, Store.suite_subjects(), &%{"subjects" => Wire.encode(&1)})
  end

  get "/v1/suites/tools" do
    answer(conn, Store.suite_manifest(:tools), &%{"manifest" => Wire.encode_manifest(&1)})
  end

  get "/v1/suites/:kind/:id" do
    subject =
      case kind do
        "agent" -> Atelier.Subject.agent(id)
        "composition" -> Atelier.Subject.composition(id)
        "tool" -> Atelier.Subject.tool(id)
        _ -> nil
      end

    if subject,
      do: answer(conn, Store.suite_manifest(subject), &%{"manifest" => Wire.encode_manifest(&1)}),
      else: error(conn, 404, "not_found", "no kind #{inspect(kind)}")
  end

  post "/v1/test_runs" do
    attrs =
      TestRun
      |> Wire.attrs(conn.body_params["attrs"] || %{})
      |> Map.put(:runner, conn.assigns.atelier_runner)

    results =
      conn.body_params |> Map.get("results", []) |> List.wrap() |> Enum.map(&Wire.result/1)

    case Store.record_test_run(attrs, results) do
      {:ok, test_run, stored} ->
        send_json(conn, 201, %{
          "test_run" => Wire.encode(test_run),
          "results" => Wire.encode(stored)
        })

      {:error, reason} ->
        refused(conn, reason)
    end
  end

  match _ do
    error(conn, 404, "not_found", "no such endpoint")
  end

  ## Answering -----------------------------------------------------------------

  defp answer(conn, result, render, opts \\ [])

  defp answer(conn, {:ok, value}, render, opts) do
    body = Jason.encode!(render.(value))
    status = Keyword.get(opts, :status, 200)

    case Keyword.get(opts, :cache) do
      nil ->
        send_encoded(conn, status, body)

      policy ->
        etag = ~s("#{:crypto.hash(:sha256, body) |> Base.url_encode64(padding: false)}")
        conn = put_resp_header(conn, "etag", etag)

        conn =
          if policy == :immutable,
            do: put_resp_header(conn, "cache-control", "private, max-age=31536000, immutable"),
            else: put_resp_header(conn, "cache-control", "private, no-cache")

        if etag in get_req_header(conn, "if-none-match"),
          do: send_resp(conn, 304, ""),
          else: send_encoded(conn, status, body)
    end
  end

  defp answer(conn, {:error, reason}, _render, _opts), do: refused(conn, reason)

  defp refused(conn, :not_found), do: error(conn, 404, "not_found", "not found")
  defp refused(conn, :stale), do: error(conn, 412, "stale", "the run changed since it was read")

  defp refused(conn, {:too_large, size, max}),
    do: error(conn, 413, "too_large", "#{size} bytes is over #{max}")

  defp refused(conn, %Ecto.Changeset{} = changeset),
    do: error(conn, 422, "invalid", Atelier.Errors.sentence(changeset))

  defp refused(conn, reason), do: error(conn, 422, "refused", describe(reason))

  defp error(conn, status, code, message),
    do: send_json(conn, status, %{"error" => %{"code" => code, "message" => message}})

  defp send_json(conn, status, data), do: send_encoded(conn, status, Jason.encode!(data))

  defp send_encoded(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, body)
  end

  defp ok(:ok), do: {:ok, :ok}
  defp ok(other), do: other

  defp describe(reason) when is_binary(reason), do: reason
  defp describe(reason), do: inspect(reason)

  defp lock_version(conn) do
    with [value | _] <- get_req_header(conn, "if-match"),
         {version, ""} <- Integer.parse(String.trim(value, "\"")) do
      {:ok, version}
    else
      _ -> :error
    end
  end

  # The body, read up to the limit and no further: a file over it is refused
  # without being held in memory first.
  defp read_upload(conn) do
    max = Atelier.Blobs.max_bytes()
    read_upload(conn, max, [])
  end

  defp read_upload(conn, remaining, acc) do
    case Plug.Conn.read_body(conn, length: min(remaining + 1, 8_000_000)) do
      {status, chunk, conn} when byte_size(chunk) > remaining ->
        _ = status
        {:too_large, conn}

      {:ok, chunk, conn} ->
        {:ok, IO.iodata_to_binary(Enum.reverse([chunk | acc])), conn}

      {:more, chunk, conn} ->
        read_upload(conn, remaining - byte_size(chunk), [chunk | acc])

      {:error, _reason} ->
        {:too_large, conn}
    end
  end

  defp uuid?(id), do: match?({:ok, _}, Ecto.UUID.cast(id))
end
