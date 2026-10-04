defmodule Atelier.Web.StreamRelay do
  @moduledoc """
  Where events a runner streamed arrive, and leave for this node's PubSub.

  The runner socket's channel and the runner API's `POST /v1/streams/events`
  both hand their batches here, so the two ways in are validated and
  broadcast by one piece of code. Each event is decoded with
  `Atelier.Stream.Event.from_map/1` — an unknown type or a malformed stream id
  is dropped, not broadcast — stamped with the name of the runner key it came
  under, and broadcast with `Atelier.Stream.broadcast/1` on
  `Atelier.Stream.topic/1` of its own stream.

  **A runner never names a PubSub topic.** The topic is built from the
  event's stream id, which is held to `Atelier.Stream.Event.valid_stream?/1`,
  so the most a runner can do is publish on `atelier:stream:*`.

  A batch is capped at `@max_batch` events; past that the rest are dropped and
  counted. Rate over time is the channel's to limit, per connection.

  Internal. The public API is `Atelier.Router`.
  """

  alias Atelier.Stream
  alias Atelier.Stream.Event

  @max_batch 500

  @doc "The most events one batch may carry."
  @spec max_batch() :: pos_integer()
  def max_batch, do: @max_batch

  @doc """
  Broadcast a batch from the runner named `runner`. Answers how many were
  relayed and how many were refused.
  """
  @spec relay(term(), String.t()) :: %{relayed: non_neg_integer(), refused: non_neg_integer()}
  def relay(events, runner) when is_list(events) do
    {batch, over} = Enum.split(events, @max_batch)

    relayed =
      Enum.reduce(batch, 0, fn data, count ->
        case Event.from_map(data) do
          {:ok, event} ->
            Stream.broadcast(%{event | runner: runner})
            count + 1

          :error ->
            count
        end
      end)

    %{relayed: relayed, refused: length(batch) - relayed + length(over)}
  end

  def relay(_events, _runner), do: %{relayed: 0, refused: 0}
end
