defmodule AtelierWeb.MixProject do
  use Mix.Project

  @version "0.1.0-dev"
  @source_url "https://github.com/rlchandler/atelier_web"
  @description "The builder: the screens where a prompt is edited, tested, " <>
                 "reviewed and published, mounted into a host's own router."

  def project do
    [
      app: :atelier_web,
      version: @version,
      elixir: "~> 1.15",
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      elixirc_paths: elixirc_paths(Mix.env()),
      elixirc_options: [warnings_as_errors: true],
      # The suite runs against Postgres or SQLite (`ATELIER_DB`), and the test
      # repo's adapter is chosen at compile time — each database its own build.
      build_path: build_path(),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      description: @description,
      package: package(),
      docs: docs(),
      name: "Atelier.Web",
      source_url: @source_url
    ]
  end

  def application do
    [extra_applications: [:logger]]
  end

  def cli do
    [preferred_envs: [precommit: :test, docs: :dev]]
  end

  # The endpoint, the router and the repo this suite is served through. The
  # seed and the stub tools are `atelier`'s and arrive compiled, in
  # `lib/atelier/test/` — one seed, from the dependency, because two copies of
  # a seed drift and the drift shows up as a screen test that passes against
  # data no host has.
  defp build_path do
    case System.get_env("ATELIER_DB") do
      "sqlite" -> "_build/sqlite"
      _ -> "_build"
    end
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_env), do: ["lib"]

  defp aliases do
    [
      setup: ["deps.get", "ecto.create --quiet -r Atelier.TestRepo"],
      test: [
        "ecto.create --quiet -r Atelier.TestRepo",
        "ecto.migrate --quiet -r Atelier.TestRepo",
        "test"
      ],
      # `format --check-formatted`, not `format`: a check that silently
      # rewrites your files and then passes is not a check, and this alias is
      # what CI runs.
      precommit: [
        "compile --warnings-as-errors",
        "deps.unlock --unused",
        "format --check-formatted",
        "test"
      ]
    ]
  end

  #   atelier            — everything the screens read and write
  #   phoenix            — the router macro, the controllers
  #   phoenix_live_view  — the screens themselves
  #
  # A host that wants the control plane and not the builder depends on
  # `atelier` and never sees any of this.
  defp deps do
    [
      sibling(:atelier),
      {:phoenix, "~> 1.7"},
      {:phoenix_live_view, "~> 1.0"},

      # The suite serves pages the way a host does, and parses them. Neither
      # reaches a host: a host brings its own server and its own parser.
      {:postgrex, ">= 0.0.0", only: :test},
      {:ecto_sqlite3, "~> 0.25", only: :test},
      {:bandit, "~> 1.0", only: :test},
      {:lazy_html, ">= 0.1.0", only: :test},
      # A runner streams to the runner socket through it; the suite connects one.
      {:slipstream, "~> 1.2", only: :test},

      # The screens run agents through a runtime; the shipped one is the
      # adapter, and the suite needs a real one to exercise a run end to end.
      sibling(:atelier_sagents, only: :test),
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  # The packages of this library depend on each other, and they are separate
  # repositories now, so a sibling has to be named rather than inherited.
  #
  # Three forms, one variable:
  #
  #   ATELIER_DEPS=hex    a version requirement — the only form Hex publishes,
  #                       and what `mix hex.publish` has to be run with
  #   ATELIER_DEPS=path   the checkout beside this one, for working on two
  #                       packages at once
  #   unset               git, which is what works before the first release
  #
  # The umbrella could not be published at all: Hex drops a sibling from the
  # tarball with a notice rather than an error, so `atelier` would have shipped
  # without `atelier_spec` and failed at the consumer's compile. That is the
  # problem this split exists to solve, and `ATELIER_DEPS=hex mix hex.build` is
  # what shows it is solved — the sibling appears under the package's
  # dependencies instead of under the excluded list.
  defp sibling(app, opts \\ []) do
    case System.get_env("ATELIER_DEPS") do
      "hex" -> {app, "~> #{@version}", opts}
      "path" -> {app, [path: "../#{app}", override: true] ++ opts}
      _ -> {app, [github: "rlchandler/#{app}", override: true] ++ opts}
    end
  end

  # `override: true` matters more here than anywhere else in the set: this
  # package reaches `atelier` directly and again through `atelier_sagents`, and
  # without it Mix refuses a diamond whose two arms name the same dependency in
  # different ways. A Hex requirement needs no override — two requirements for
  # one package is what Hex's resolver is for.

  defp package do
    [
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib mix.exs README.md LICENSE)
    ]
  end

  # One name, because one name is the whole public surface: a host writes
  # `use Atelier.Router` in its own router and gets the screens. Everything else
  # here is a LiveView, and a LiveView is not something a host calls.
  defp docs do
    groups = groups_for_modules()
    published = Enum.flat_map(groups, fn {_group, modules} -> modules end)

    [
      main: "readme",
      extras: ["README.md"],
      # The README's screenshots, at the same relative path as on GitHub.
      assets: %{"docs/images" => "docs/images"},
      output: if(internal_docs?(), do: "doc/internal", else: "doc"),
      filter_modules: fn module, _metadata -> internal_docs?() or module in published end,
      groups_for_modules: groups
    ]
  end

  @doc false
  def groups_for_modules, do: [{"Installing it", [Atelier.Router]}]

  defp internal_docs?, do: System.get_env("ATELIER_INTERNAL_DOCS") == "1"
end
