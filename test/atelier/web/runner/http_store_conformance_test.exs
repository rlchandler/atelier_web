defmodule Atelier.Web.Runner.HTTPStoreConformanceTest do
  @moduledoc """
  The HTTP store, over a real socket to the runner API, against the suite every
  store has to pass — the same one `Atelier.Store.Ecto` passes in `atelier`.

  This is the claim the whole design rests on: a runner across a network gets
  the database's answers, including under concurrency. Two drivers on one run,
  each in its own process, each going through HTTP, run each node once.
  """

  use Atelier.Test.DataCase, async: false

  setup do
    Atelier.RunnerServer.start!()
    :ok
  end

  # The kit sets `:atelier, :store`; the runner reads `:atelier_runner` first,
  # which `Atelier.RunnerServer.start!/0` pointed at the HTTP store with its
  # URL — so that is the store under test.
  use Atelier.Test.StoreConformance,
    store: Atelier.Store.HTTP,
    world: &Atelier.Test.StoreWorld.build/0
end

defmodule Atelier.Web.Runner.HTTPStoreReachTest do
  @moduledoc "One that passes forever proves nothing: the conformance suite above really crossed HTTP."

  use Atelier.Test.DataCase, async: false

  setup do
    Atelier.RunnerServer.start!()
    world = Atelier.Test.StoreWorld.build()
    test = self()

    :telemetry.attach(
      "reach-#{inspect(test)}",
      [:atelier_runner, :store, :request],
      fn _event, _measurements, meta, _ -> send(test, {:request, meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach("reach-#{inspect(test)}") end)
    %{world: world}
  end

  test "a store call is an HTTP request that answers 200", %{world: world} do
    assert Atelier.Config.store() == Atelier.Store.HTTP
    assert {:ok, %Atelier.Definition{}} = Atelier.Store.live_definition(world.agent_key)
    assert_receive {:request, %{method: :get, path: "/v1/agents/" <> _, status: 200}}
  end
end
