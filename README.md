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

## Install

```elixir
{:atelier_web, github: "rlchandler/atelier_web"}
```

Not on Hex yet. It brings `atelier` with it, and through that `atelier_spec`.

## License

Apache-2.0.
