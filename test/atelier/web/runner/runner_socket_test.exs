defmodule Atelier.Web.Runner.RunnerSocketTest do
  @moduledoc """
  The runner socket and its channel: who may connect, and that what a runner
  pushes reaches this application's PubSub — on its own stream's topic and no
  other, stamped with the key it came under.
  """

  use ExUnit.Case, async: false

  import Phoenix.ChannelTest

  alias Atelier.Stream.Event
  alias Atelier.Web.RunnerSocket

  @endpoint Atelier.TestEndpoint
  @key "runner-socket-test-key-0123456789"

  setup do
    previous = Application.get_env(:atelier, :runner_keys)
    Application.put_env(:atelier, :runner_keys, build_pool: @key)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:atelier, :runner_keys, previous),
        else: Application.delete_env(:atelier, :runner_keys)
    end)
  end

  defp connected(key \\ @key),
    do: connect(RunnerSocket, %{}, connect_info: %{x_headers: [{"x-atelier-runner-key", key}]})

  defp event(stream, type, data, seq \\ 0),
    do: Event.to_map(%Event{stream: stream, type: type, data: data, seq: seq})

  test "a runner with a key connects; one without, or with the wrong one, does not" do
    assert {:ok, socket} = connected()
    assert socket.assigns.atelier_runner == "build_pool"
    assert :error = connected("wrong-key-wrong-key-wrong")
    assert :error = connect(RunnerSocket, %{})

    # The connect param, for a client that cannot set headers.
    assert {:ok, _} = connect(RunnerSocket, %{"key" => @key})
  end

  test "closed until a key is configured" do
    Application.put_env(:atelier, :runner_keys, [])
    assert :error = connected()
  end

  test "pushed events reach PubSub on their stream's topic, stamped with the runner" do
    {:ok, socket} = connected()
    {:ok, _reply, socket} = subscribe_and_join(socket, "runner:stream", %{})
    :ok = Atelier.Stream.subscribe("conv-9")

    push(socket, "events", %{
      "events" => [
        event("conv-9", :delta, %{"text" => "Hel"}, 0),
        event("conv-9", :delta, %{"text" => "lo"}, 1),
        %{"stream" => "conv-9", "type" => "not_a_type"},
        event("bad stream id", :delta, %{"text" => "x"})
      ]
    })

    assert_receive {:atelier_stream, "conv-9", %Event{type: :delta, seq: 0, runner: "build_pool"}}
    assert_receive {:atelier_stream, "conv-9", %Event{type: :delta, seq: 1}}
    refute_receive {:atelier_stream, _, _}, 100
  end

  test "no other topic can be joined" do
    # The socket routes one topic; anything else has no channel at all.
    {:ok, socket} = connected()

    assert_raise RuntimeError, ~r/no channel found/, fn ->
      subscribe_and_join(socket, "atelier:versions", %{})
    end
  end

  test "a connection over its rate has the rest of the second dropped" do
    Application.put_env(:atelier, :stream_rate_limit, 3)
    on_exit(fn -> Application.delete_env(:atelier, :stream_rate_limit) end)

    {:ok, socket} = connected()
    {:ok, _reply, socket} = subscribe_and_join(socket, "runner:stream", %{})
    :ok = Atelier.Stream.subscribe("flood")

    events = for n <- 0..9, do: event("flood", :delta, %{"text" => "#{n}"}, n)
    push(socket, "events", %{"events" => events})

    for n <- 0..2, do: assert_receive({:atelier_stream, "flood", %Event{seq: ^n}})
    refute_receive {:atelier_stream, "flood", _}, 100
  end
end
