# Atelier.Web

The builder: the screens where a prompt is edited, tested, reviewed and
published, mounted into a host's own router.

Part of [Atelier](https://github.com/rlchandler/atelier). Start there — this
package is optional, and a host that only stores and reviews definitions through
its own interface never takes it.

## What it is

One public name. A host writes this in its router and gets every screen:

```elixir
scope "/" do
  pipe_through :browser
  use Atelier.Router
end
```

Everything behind it — the agent list, the draft editor, the diff, the change
request, the regression suite, the run and trace views, the assistant panel — is
a LiveView, and a LiveView is not something a host calls.

The screens need an endpoint, a `:live_socket_js` path pointing at your own
LiveView bundle, and the control plane configured. See the
[install steps](https://github.com/rlchandler/atelier#install).

## The runner API

The second thing a host can mount: the API a runner with no database calls
instead of one — `atelier_runner` configured with `Atelier.Store.HTTP`, in a
Fly sprite or any sandbox that cannot reach Postgres.

```elixir
scope "/" do
  atelier_runner_api "/atelier/api/runner"
end
```

```elixir
config :atelier, runner_keys: [build_pool: System.get_env("ATELIER_RUNNER_KEY")]
```

Outside any browser pipeline: a runner authenticates with its own key, and the
API answers 404 to everything until one is configured. Every endpoint is a thin
coat over `Atelier.Store.Ecto`, so a runner across a network gets the
database's answers. See
[`docs/remote-runner.md`](https://github.com/rlchandler/atelier/blob/main/docs/remote-runner.md).

## The runner socket

For runners that stream what their agents do over a channel rather than the
runner API — mounted in the host's **endpoint**:

```elixir
socket "/atelier/runner_socket", Atelier.Web.RunnerSocket,
  websocket: [connect_info: [:x_headers]], longpoll: false
```

Same keys as the runner API; every event is re-broadcast on the host's PubSub
under its stream's topic, where `Atelier.Stream.subscribe/1` hears it. The
builder's trace, composition-run and run-dialog views show a live run's stream.

## Install

```elixir
{:atelier_web, github: "rlchandler/atelier_web"}
```

Not on Hex yet. It brings `atelier` with it, and through that `atelier_spec`.

## License

Apache-2.0.
