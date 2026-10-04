defmodule Atelier.Web.RunnerChannel do
  @moduledoc """
  The channel a runner pushes stream events on: `"events"` with
  `%{"events" => [...]}`, each relayed by `Atelier.Web.StreamRelay` onto this
  application's PubSub.

  Rate-limited per connection: at most `config :atelier, stream_rate_limit:`
  events a second (2,000 by default). Past that, the rest of the second's
  events are dropped — a runner gone wrong cannot flood the host's PubSub, and
  streams are best effort anyway.

  Internal. The public API is `Atelier.Router`.
  """

  use Phoenix.Channel

  alias Atelier.Web.StreamRelay

  @impl true
  def join("runner:stream", _params, socket),
    do: {:ok, assign(socket, window: {0, 0})}

  def join(_topic, _params, _socket), do: {:error, %{reason: "unknown topic"}}

  @impl true
  def handle_in("events", %{"events" => events}, socket) when is_list(events) do
    {allowed, socket} = allow(socket, length(events))
    StreamRelay.relay(Enum.take(events, allowed), socket.assigns.atelier_runner)
    {:noreply, socket}
  end

  def handle_in(_event, _payload, socket), do: {:noreply, socket}

  # A fixed one-second window: how many of `count` this second may take.
  defp allow(socket, count) do
    now = System.monotonic_time(:second)
    limit = Atelier.Config.env(:stream_rate_limit, 2_000)

    {second, used} =
      case socket.assigns.window do
        {^now, used} -> {now, used}
        _ -> {now, 0}
      end

    allowed = max(min(count, limit - used), 0)
    {allowed, assign(socket, window: {second, used + allowed})}
  end
end
