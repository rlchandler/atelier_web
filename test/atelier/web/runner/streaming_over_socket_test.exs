defmodule Atelier.Web.Runner.StreamingOverSocketTest do
  @moduledoc """
  The whole streaming path, from a process whose only routes to the host are
  the runner API and the runner socket — what a runner in a sandbox does.

  A composition runs through `Atelier.Store.HTTP`; what it does goes over a
  real WebSocket (Slipstream, `Atelier.Stream.Remote.Channel`) to
  `Atelier.Web.RunnerSocket`, and a test process subscribed on this
  application's PubSub watches it happen. With no socket configured, the same
  events go over `POST /v1/streams/events` instead.
  """

  use Atelier.Test.DataCase, async: false

  alias Atelier.Stream.Event

  setup do
    Atelier.RunnerServer.start!()
    world = Atelier.Test.StoreWorld.build()
    on_exit(fn -> Application.delete_env(:atelier_runner, :stream_socket) end)
    %{world: world}
  end

  defp start_socket! do
    {:ok, _} = start_supervised(Atelier.RunnerSocketEndpoint)
    {:ok, {_ip, port}} = Atelier.RunnerSocketEndpoint.server_info(:http)

    Application.put_env(
      :atelier_runner,
      :stream_socket,
      "ws://localhost:#{port}/atelier/runner_socket/websocket"
    )

    {:ok, _} = start_supervised(Atelier.Stream.Remote.Channel)
    wait_joined(50)
  end

  # Joined when a batch of nothing is taken.
  defp wait_joined(0), do: flunk("the runner never joined the channel")

  defp wait_joined(n) do
    case Atelier.Stream.Remote.Channel.push_batch([]) do
      :ok ->
        :ok

      {:error, _} ->
        Process.sleep(50)
        wait_joined(n - 1)
    end
  end

  defp events(stream, acc \\ []) do
    receive do
      {:atelier_stream, ^stream, %Event{} = event} ->
        if event.type in [:done, :error],
          do: Enum.reverse([event | acc]),
          else: events(stream, [event | acc])
    after
      3_000 -> Enum.reverse(acc)
    end
  end

  defp run_and_watch(world, stream) do
    {:ok, _} = start_supervised(Atelier.Stream.Remote)
    :ok = Atelier.Stream.subscribe(stream)
    {:ok, version} = Atelier.Store.composition_version(world.composition_version_id)

    {:ok, run} = Atelier.Runner.run_composition(version, %{"topic" => "otters"}, stream: stream)
    :ok = Atelier.Stream.Remote.flush()
    {run, events(stream)}
  end

  test "over the socket: every node, the replies, then done — stamped with the runner", %{
    world: w
  } do
    start_socket!()
    # Nothing may go the other way: this proves the channel carried them.
    Application.put_env(:atelier_runner, :stream_fallback, false)
    on_exit(fn -> Application.delete_env(:atelier_runner, :stream_fallback) end)

    {run, events} = run_and_watch(w, "over-socket")

    assert run.status == "completed"
    assert hd(events).type == :started
    assert %Event{type: :done, data: %{"status" => "completed"}} = List.last(events)
    assert Enum.all?(events, &(&1.runner == "conformance"))

    started = for %{type: :node, node_id: id, data: %{"event" => "started"}} <- events, do: id
    assert Enum.sort(started) == ~w(join left right start)
    assert Enum.any?(events, &(&1.type == :delta))
  end

  test "with no socket, over the runner API", %{world: w} do
    {run, events} = run_and_watch(w, "over-http")

    assert run.status == "completed"
    assert %Event{type: :done} = List.last(events)
    assert Enum.any?(events, &(&1.type == :delta))
  end
end
