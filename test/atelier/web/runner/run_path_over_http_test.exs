defmodule Atelier.Web.Runner.RunPathOverHTTPTest do
  @moduledoc """
  The whole run path, from a process whose only route to the database is the
  runner API — what a runner in a sandbox does, end to end.

  The conformance suite holds each store call to the database's answer; this
  holds the callers: the engine through a fan-out, a gate and an approval, an
  agent run, both kinds of suite, and trace capture landing where the screens
  read it.
  """

  use Atelier.Test.DataCase, async: false

  alias Atelier.Engine
  alias Atelier.Store

  setup do
    Atelier.RunnerServer.start!()
    world = Atelier.Test.StoreWorld.build()

    {:ok, _tool_case} =
      Atelier.create_test_case(
        %{
          subject: "tool",
          origin: "ui",
          tool_name: world.tool_name,
          name: "over http",
          arguments: %{},
          assertions: [%{"tier" => "tool_schema", "kind" => "accepts", "config" => %{}}]
        },
        Atelier.Test.author()
      )

    assert Atelier.Config.store() == Atelier.Store.HTTP
    %{world: world}
  end

  test "a composition, to the end", %{world: w} do
    {:ok, version} = Store.composition_version(w.composition_version_id)

    assert {:ok, run} = Engine.run(version, %{"topic" => "otters"})
    assert run.status == "completed"
    assert length(Engine.node_runs(run)) == w.composition_node_count

    # Read back the ordinary way: what the screens would show.
    stored = Atelier.Runs.get(run.id)
    assert stored.status == "completed"
  end

  test "an agent run, recorded where the screens read runs", %{world: w} do
    {:ok, fixture} = Store.get_fixture(w.fixture_id)
    definition = Atelier.Runner.resolve(w.agent_key)

    assert {:ok, run} = Atelier.Runner.run(w.run_subject, definition, fixture)
    assert run.status == "completed"
    assert Atelier.Runs.get(run.id).fixture_id == w.fixture_id
  end

  test "a suite of agent cases, and one of tool cases", %{world: w} do
    definition = Atelier.Runner.resolve(w.agent_key)

    assert {:ok, test_run} = Atelier.Runner.run_suite(w.suite_subject, definition)
    assert test_run.total == length(test_run.results)
    assert Atelier.Tests.get_run(test_run.id)

    assert {:ok, tool_run} = Atelier.Runner.run_tool_suite(tool_name: w.tool_name)
    assert tool_run.total >= 1
  end

  test "trace capture lands in the trace tables" do
    trace_id = Atelier.Traces.Capture.start(agent_id: "over-http", kind: "chat")

    Atelier.Traces.Capture.emit(trace_id, "llm_message", %{
      "message" => %{"role" => "assistant", "content" => "hi"}
    })

    Atelier.Traces.Capture.finish(trace_id, %{"messages" => []})
    Atelier.Test.flush_traces()

    assert Enum.map(Atelier.trace_events(trace_id), & &1.type) ==
             ["trace_started", "llm_message", "state_after"]
  end
end
