defmodule Atelier.Web.RunnerSocket do
  @moduledoc """
  The socket a runner streams over: what an agent in a sandbox is doing, as it
  does it, onto this application's PubSub.

  Mounted in the host's **endpoint** — that is where Phoenix sockets live, not
  the router:

      socket "/atelier/runner_socket", Atelier.Web.RunnerSocket,
        websocket: [connect_info: [:x_headers]],
        longpoll: false

  A runner (`atelier_runner` with `config :atelier_runner, stream_socket:`)
  connects with one of `config :atelier, runner_keys:` in an
  `x-atelier-runner-key` header — or a `key` connect param, for a client that
  cannot set headers — and joins `"runner:stream"` (`Atelier.Web.RunnerChannel`).
  Closed, like the runner API, until a key is configured. The name of the key
  is recorded on every event it relays.

  Internal. The public API is `Atelier.Router`.
  """

  use Phoenix.Socket

  alias Atelier.RunnerKeys

  channel("runner:stream", Atelier.Web.RunnerChannel)

  @impl true
  def connect(params, socket, connect_info) do
    with true <- RunnerKeys.serving?(),
         key when is_binary(key) <- key(params, connect_info),
         {:ok, name} <- RunnerKeys.authenticate(key) do
      {:ok, assign(socket, :atelier_runner, name)}
    else
      _ -> :error
    end
  end

  @impl true
  def id(socket), do: "atelier_runner_socket:" <> socket.assigns.atelier_runner

  defp key(params, connect_info) do
    header =
      Enum.find_value(connect_info[:x_headers] || [], fn
        {"x-atelier-runner-key", value} -> value
        _ -> nil
      end)

    header || params["key"]
  end
end
