# uji.plugin and uji.service

A plugin owns everything it sets up. While a plugin loads, and in any task it
starts, uji records the event handlers, commands, tools, actions, context
functions, providers, services, toolbar items, statuses, overlays, tasks and
timers it registers. Unloading the plugin undoes them in reverse order and
cancels the tasks and timers it started. Plugins do nothing special for this:
the usual `uji.*` calls are enough.

## uji.plugin.list()

Returns the plugins uji has loaded, oldest first, each with `name` and `path`.

## uji.plugin.unload(name)

Unloads the plugin and undoes its effects. Returns `true` when it was loaded.

## uji.plugin.reload(name)

Unloads the plugin and loads its file again. Returns `true` when it was
loaded.

## uji.plugin.component(spec)

Registers a component that runs only while the services it injects exist. A
plugin file can also return its spec and uji registers it for it.

| Key | Type | Required | Meaning |
|---|---|---|---|
| `name` | string | no | The name in notices. The plugin's name when the plugin returns the spec. |
| `inject` | table | no | Service names the component needs. |
| `config` | any | no | Passed to `setup`. |
| `setup` | function | yes | Runs as `setup(ctx, config)` while every injected service exists. |

Injected services are fields of `ctx`: `ctx.metrics` is the value of the
`"metrics"` service. When an injected service goes away or is replaced, uji
undoes the component's effects and runs `setup` again when the services are
there. `uji.plugin.component` returns a table with `remove()` and
`reconfigure(config)`, which undoes the effects and runs `setup` again with
the new configuration.

```lua
return {
  inject = { "metrics" },
  setup = function(ctx, config)
    uji.ui.status(function()
      return ctx.metrics.view()
    end)
  end,
}
```

## uji.service.provide(name, value)

Provides a service under `name` and returns a table with `remove()`. Calling
it again replaces the value and reruns the components that inject it. Inside
a plugin, unloading the plugin removes the service.

## uji.service.get(name)

Returns the value of the service, or `nil` when nothing provides it.

## uji.service.has(name)

Returns `true` while the service is provided.

## uji.service.list()

Returns the names of the provided services, sorted.
