# Atelier.Web

**The builder UI for Atelier.** Phoenix LiveView screens where people browse
agents, edit a prompt in a draft, run it against saved inputs, review a change
request, publish, roll back and read traces. You mount them inside your own
Phoenix router, behind your own authentication. This package also serves the
API that remote runners use.

It is part of [Atelier](https://github.com/rlchandler/atelier), a library for
versioned agent definitions in Elixir: edit a prompt, test it, review the
change, publish it without a deploy and roll it back. **If you are new to
Atelier, start with the [main README](https://github.com/rlchandler/atelier#readme).**
This package is optional: an application that manages definitions only through
code never needs it.

> **Status: pre-release.** Not on Hex yet. Install from git.

## What it does

One line in your router gives you every screen:

- **Agents**: the list, each agent's live version, its version history and
  rollback
- **Draft editor**: prompt, model, tools, middleware and context variables, with
  a run dialog for trying the draft before saving
- **Testing**: fixtures, test cases, suite runs and their results
- **Change requests**: the diff, what the change reaches, test evidence, approval
  and publish
- **Traces**: every captured run, turn by turn, with a button that turns any
  turn into a fixture
- **Compositions**: multi-agent arrangements, their drafts, runs and traces
- **Tools and environments**: the tool catalog, and transfers between
  environments
- **The assistant**: an **Ask** panel on every screen that reads the page and
  edits on the person's behalf

The screenshots below come from the
[`hello_agent`](https://github.com/rlchandler/atelier_examples/tree/main/hello_agent)
and [`story_driver`](https://github.com/rlchandler/atelier_examples/tree/main/story_driver)
example apps.

![The hello agent's page, showing its live version, model, tools and system prompt](docs/images/agent.png)

![The draft editor with an edited system prompt](docs/images/draft.png)

![A change request showing a two-line prompt diff and its evidence](docs/images/change-request.png)

![A trace of the hello agent calling the clock tool](docs/images/trace.png)

![The story composition: two agent nodes with an approval gate](docs/images/composition.png)

It also provides two endpoints for agents that run outside your application:

- **The runner API.** A runner in a sandbox with no database (`atelier_runner`
  configured with `Atelier.Store.HTTP`) reads and writes through it.
- **The runner socket.** Runners stream what their agents are doing over it,
  and events are re-broadcast on your PubSub.

## Installation

```elixir
# mix.exs
def deps do
  [
    {:atelier_web, github: "rlchandler/atelier_web"},
    # a runtime adapter, to run agents from the builder
    {:atelier_sagents, github: "rlchandler/atelier_sagents"}
  ]
end
```

This brings `atelier` (and through it `atelier_runner` and `atelier_spec`) with
it. It requires Elixir 1.15 or later, Phoenix 1.7+ and Phoenix LiveView 1.0+.

Set up the control plane first by following the main README's
[installation steps](https://github.com/rlchandler/atelier#installation): config,
supervision tree and migrations.

## Usage

### Mount the screens

The screens expand inside your router rather than behind a `forward`, so your
pipelines, session and authentication apply:

```elixir
# lib/my_app_web/router.ex
defmodule MyAppWeb.Router do
  use MyAppWeb, :router
  use Atelier.Router

  scope "/" do
    pipe_through [:browser, :require_admin, MyAppWeb.Plugs.AtelierActor]
    atelier "/agents"
  end
end
```

Atelier never authenticates anyone. Your pipeline decides who the person is and
what they may do, and puts an `Atelier.Actor` in `conn.assigns.atelier_actor`:

```elixir
defmodule MyAppWeb.Plugs.AtelierActor do
  @behaviour Plug

  def init(opts), do: opts

  def call(conn, _opts) do
    user = conn.assigns.current_user
    actor = Atelier.Actor.new(user.id, name: user.name, permissions: Atelier.Actor.permissions())
    Plug.Conn.assign(conn, :atelier_actor, actor)
  end
end
```

`Atelier.Actor.permissions()` grants everything (view, draft, execute, approve,
publish). Pass a subset for people who should, say, only draft.

### Point it at your LiveView client

The builder loads **your** LiveView JavaScript bundle, so the client always
matches your `phoenix_live_view` version. Give it the path, and your endpoint so
it can resolve the digested path in production:

```elixir
config :atelier,
  endpoint: MyAppWeb.Endpoint,
  live_socket_js: "/assets/js/app.js"
```

### The runner API (optional)

For runners in sandboxes that cannot reach your database. Mount it outside any
browser pipeline, because runners authenticate with their own key:

```elixir
scope "/" do
  atelier_runner_api "/atelier/api/runner"
end
```

```elixir
config :atelier, runner_keys: [build_pool: System.get_env("ATELIER_RUNNER_KEY")]
```

The API answers 404 to everything until a key is configured. Each endpoint is a
thin layer over `Atelier.Store.Ecto`, so a runner across the network gets the
same answers as one next to the database. See
[`docs/remote-runner.md`](https://github.com/rlchandler/atelier/blob/main/docs/remote-runner.md).

### The runner socket (optional)

For runners that stream over a channel instead of the runner API, mount the
socket in your **endpoint**:

```elixir
socket "/atelier/runner_socket", Atelier.Web.RunnerSocket,
  websocket: [connect_info: [:x_headers]],
  longpoll: false
```

It accepts the same keys as the runner API. Every event is re-broadcast on your
PubSub, where `Atelier.Stream.subscribe/1` receives it, and the builder's trace
and run views show live runs as they stream.

### Examples

[`hello_agent`](https://github.com/rlchandler/atelier_examples/tree/main/hello_agent)
mounts the builder at `/atelier` and the runner API beside it. Its
`lib/hello_agent_web/router.ex` and `lib/hello_agent_web/plugs/actor.ex` are a
complete, working version of the snippets above.

## Contributing

Contributions are welcome. For anything larger than a small fix, please open an
issue first.

The suite serves real pages and needs Postgres. It connects as
`PGUSER`/`PGPASSWORD`/`PGHOST`, falling back to your local user, or reads a
gitignored `config/test_local.exs`.

```bash
git clone https://github.com/rlchandler/atelier_web.git
cd atelier_web
mix setup                    # deps.get, and create the test database
mix test
ATELIER_DB=sqlite mix test   # the same suite on SQLite
mix precommit                # what CI runs: warnings as errors, formatting, tests
```

The toolchain is pinned in `.tool-versions` (Elixir 1.19.2 on OTP 28.2). Most
changes here also touch `atelier`. Clone the Atelier repositories side by side
and set `ATELIER_DEPS=path` so this package uses your local checkouts instead of
git `main`. CI checks out sibling branches with the same name as yours. See
[Contributing](https://github.com/rlchandler/atelier#contributing) in the main
README for the full workflow and the rules the code is built under.

To see your changes in a real host, run
[`hello_agent`](https://github.com/rlchandler/atelier_examples/tree/main/hello_agent)
with `ATELIER_DEPS=path` and open `http://localhost:4401/atelier`.

## License

Licensed under the [Apache License, Version 2.0](https://github.com/rlchandler/atelier_web/blob/main/LICENSE).

Unless you explicitly state otherwise, any contribution you intentionally submit
for inclusion in this work is licensed as above, without any additional terms or
conditions.
