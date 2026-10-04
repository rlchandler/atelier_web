defmodule Atelier.Web.LiveStreamScreensTest do
  @moduledoc """
  The builder shows a run as it happens: the trace screen and the composition-run
  screen listen to a live run's stream, and the run dialog streams a fixture run
  while it is going — then each falls back to the record once the run is done.
  """

  use Atelier.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Atelier.Stream
  alias Atelier.Stream.Event

  setup do
    %{world: Atelier.Test.StoreWorld.build()}
  end

  defp say(stream, type, data, extra \\ []),
    do: Stream.broadcast(struct(Event, [stream: stream, type: type, data: data] ++ extra))

  test "the trace screen shows a live trace's reply as it is written, then the record", %{
    conn: conn
  } do
    {:ok, trace} =
      Atelier.Traces.insert_trace(%{
        agent_id: "live",
        agent_key: "conversation",
        kind: "chat",
        status: "running",
        started_at: DateTime.utc_now()
      })

    {:ok, _} =
      Atelier.Traces.insert_event(%{
        trace_id: trace.id,
        seq: 0,
        type: "trace_started",
        payload: %{"trace" => %{"agent_id" => "live", "kind" => "chat", "stream" => "trace-live"}}
      })

    {:ok, view, html} = live(conn, "/atelier/agents/traces/#{trace.id}")
    refute html =~ "streaming"

    say("trace-live", :tool_call, %{"name" => "code_scan"})
    say("trace-live", :delta, %{"text" => "Hello, "})
    say("trace-live", :delta, %{"text" => "Ada"})

    html = render(view)
    assert html =~ "streaming"
    assert html =~ "calling code_scan"
    assert html =~ "Hello, Ada"

    say("trace-live", :done, %{"status" => "completed"})
    refute render(view) =~ "streaming"
  end

  test "the composition-run screen shows each node writing, and reloads as nodes change", %{
    conn: conn,
    world: w
  } do
    {:ok, version} = Atelier.Store.composition_version(w.composition_version_id)
    {:ok, run} = Atelier.Engine.start(version, %{"topic" => "otters"}, stream: "comp-live")

    {:ok, view, _html} =
      live(conn, "/atelier/agents/compositions/#{w.composition_key}/traces/#{run.id}")

    say("comp-live", :node, %{"event" => "started"}, node_id: "start", run_id: run.id)
    say("comp-live", :delta, %{"text" => "thinking about otters"}, node_id: "start")

    html = render(view)
    assert html =~ "thinking about otters"
    assert html =~ ~s|data-live-stream="comp-live"|

    say("comp-live", :done, %{"status" => "completed"})
    refute render(view) =~ ~s|data-live-stream="comp-live"|
  end

  test "the run dialog streams a fixture run while it goes, then shows what was recorded", %{
    conn: conn,
    world: w
  } do
    test = self()

    # The stubbed agent says which stream it is on, then waits to be let go —
    # so the test can watch the dialog mid-run.
    Atelier.Test.install_stub_runtime(
      content: fn _definition, _input, opts ->
        send(test, {:running, self(), opts[:stream_id]})

        receive do
          :go -> "the whole answer"
        after
          5_000 -> "timed out"
        end
      end
    )

    {:ok, view, _html} = live(conn, "/atelier/agents/#{w.agent_key}/fixtures")
    view |> element("button[phx-click=run_fixture]") |> render_click()

    view
    |> form("form[phx-submit=rt_run]", %{"fixture_id" => w.fixture_id, "mode" => "replay"})
    |> render_submit()

    assert_receive {:running, task, "builder-" <> _ = stream}, 2_000
    assert render(view) =~ "Running…"

    say(stream, :delta, %{"text" => "the whole"})
    assert render(view) =~ "the whole"

    send(task, :go)
    html = render_async(view)

    assert html =~ "recorded"
    assert html =~ "the whole answer"
    refute html =~ "Running…"
  end
end
