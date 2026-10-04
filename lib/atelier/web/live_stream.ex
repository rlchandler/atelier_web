defmodule Atelier.Web.LiveStream do
  @moduledoc """
  What a builder screen shows while a run is still going: the reply as it is
  written, the tools it calls as it calls them — from the run's stream
  (`Atelier.Stream`), wherever the agent is running.

  A screen listens with `listen/2`, folds each `{:atelier_stream, …}` message in
  with `apply/2`, and renders `live/1`. What a stream shows is never the
  record: when `done` or `error` arrives the screen reloads the run or trace it
  was showing and drops the live view, because the recorded run — not the
  concatenation of what streamed — is what happened.

  State is a map, keyed by node so a composition's nodes running at once each
  have their own text; a plain run is the `nil` node.

  Internal. The public API is `Atelier.Router`.
  """

  use Phoenix.Component

  alias Atelier.Stream.Event

  @max_text 20_000

  @typedoc "What a screen holds for a live stream."
  @type t :: %{
          stream: String.t(),
          text: %{(String.t() | nil) => String.t()},
          tools: %{(String.t() | nil) => [String.t()]},
          gap?: boolean()
        }

  @doc """
  Subscribe the screen to `stream` and start an empty live view, once the
  socket is connected. A nil stream — a run nobody asked to stream — is no live
  view at all.
  """
  @spec listen(Phoenix.LiveView.Socket.t(), String.t() | nil) :: Phoenix.LiveView.Socket.t()
  def listen(socket, nil), do: assign(socket, live: nil)

  def listen(socket, stream) do
    if Phoenix.LiveView.connected?(socket) do
      Atelier.Stream.subscribe(stream)
      assign(socket, live: new(stream))
    else
      assign(socket, live: nil)
    end
  end

  @doc "Stop listening."
  @spec stop(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def stop(%{assigns: %{live: %{stream: stream}}} = socket) do
    Atelier.Stream.unsubscribe(stream)
    assign(socket, live: nil)
  end

  def stop(socket), do: assign(socket, live: nil)

  @doc "An empty live view of `stream`."
  @spec new(String.t()) :: t()
  def new(stream), do: %{stream: stream, text: %{}, tools: %{}, gap?: false}

  @doc """
  Fold one event in. `{:open, live}` while the stream goes on; `{:closed, live}`
  on `done` or `error`, when the screen should reload what it shows.
  """
  @spec apply(t(), Event.t()) :: {:open, t()} | {:closed, t()}
  def apply(live, %Event{type: type} = _event) when type in [:done, :error], do: {:closed, live}

  def apply(live, %Event{type: :delta, node_id: node, data: %{"text" => text}}),
    do:
      {:open,
       update_in(live, [:text], &Map.update(&1, node, cap(text), fn t -> cap(t <> text) end))}

  # A whole message replaces what streamed for it: it is what was said.
  def apply(live, %Event{type: :message, node_id: node, data: data}),
    do: {:open, put_in(live, [:text, node], cap(data["text"] || ""))}

  def apply(live, %Event{type: :tool_call, node_id: node, data: %{"name" => name}}),
    do: {:open, add_tool(live, node, "calling #{name}")}

  def apply(live, %Event{type: :tool_result, node_id: node, data: %{"name" => name} = data}),
    do: {:open, add_tool(live, node, "#{name} #{if data["ok?"], do: "answered", else: "failed"}")}

  def apply(live, %Event{type: :gap}), do: {:open, %{live | gap?: true}}
  def apply(live, _event), do: {:open, live}

  defp add_tool(live, node, line),
    do: update_in(live, [:tools], &Map.update(&1, node, [line], fn lines -> lines ++ [line] end))

  defp cap(text) when byte_size(text) > @max_text,
    do: "…" <> binary_part(text, byte_size(text) - @max_text, @max_text)

  defp cap(text), do: text

  @doc "What one node — or a plain run, `nil` — is writing right now."
  attr(:live, :map, default: nil)
  attr(:node, :string, default: nil)

  def live(assigns) do
    assigns =
      assign(assigns,
        text: assigns.live && assigns.live.text[assigns.node],
        tools: (assigns.live && assigns.live.tools[assigns.node]) || []
      )

    ~H"""
    <div :if={@live && (@text || @tools != [])} class="ab-var ab-live" data-live-stream={@live.stream}>
      <span class="ab-facet-label">Live</span>
      <span class="ab-pill ok">streaming</span>
      <span :if={@live.gap?} class="ab-pill warn" title="Some of the output was not shown live; the recorded run has all of it">
        some output not shown live
      </span>
      <p :for={line <- @tools} class="ab-mono ab-desc">{line}</p>
      <pre :if={@text} class="ab-prompt">{@text}</pre>
    </div>
    """
  end
end
