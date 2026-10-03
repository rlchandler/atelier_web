defmodule Atelier.RunnerServer do
  @moduledoc """
  The runner API served for real, on a port, for a suite that wants to reach it
  the way a runner in a sandbox does — through `Atelier.Store.HTTP`, over TCP.
  """

  @key "conformance-runner-key-0123456789"

  @doc "The key the server accepts, under the name `conformance`."
  def key, do: @key

  @doc """
  Serve the runner API and point `Atelier.Store.HTTP` at it. Call from a test's
  setup; everything is undone on exit.
  """
  def start!(test_pid \\ self()) do
    previous_keys = Application.get_env(:atelier, :runner_keys)
    Application.put_env(:atelier, :runner_keys, conformance: @key)

    {:ok, pid} =
      ExUnit.Callbacks.start_supervised(
        {Bandit, plug: Atelier.Web.RunnerAPI, port: 0, ip: :loopback, startup_log: false}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(pid)

    previous_store = Application.get_env(:atelier_runner, :store)

    Application.put_env(
      :atelier_runner,
      :store,
      {Atelier.Store.HTTP, base_url: "http://localhost:#{port}", key: @key, retries: 0}
    )

    ExUnit.Callbacks.on_exit(fn ->
      restore(:atelier, :runner_keys, previous_keys)
      restore(:atelier_runner, :store, previous_store)
    end)

    _ = test_pid
    port
  end

  defp restore(app, key, nil), do: Application.delete_env(app, key)
  defp restore(app, key, value), do: Application.put_env(app, key, value)
end
