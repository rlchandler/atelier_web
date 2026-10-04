# Which framework this suite's host has. Set here rather than in `config/`
# because a runtime is a host's choice, and this file is where this package
# says which host it is standing in for.
# The screens drive real runs, so the suite needs a real adapter behind them.
Application.put_env(:atelier, :runtime, Atelier.Runtime.Sagents)

# The builder's suite adds the endpoint its screens are served from. The repo,
# the pubsub and the seed are `atelier`'s — the rows a host would have.
:ok = Atelier.Test.Tree.start([Atelier.TestEndpoint])

Ecto.Adapters.SQL.Sandbox.mode(Atelier.TestRepo, :manual)

# What is about one database in particular is tagged with it and skipped on the
# other (`ATELIER_DB`).
other_database = if System.get_env("ATELIER_DB") == "sqlite", do: :postgres, else: :sqlite

ExUnit.start(exclude: [other_database])
