local event = require("uji.core.event")
local plugin = require("uji.core.plugin")
local sandbox = require("support.sandbox")
local scope = require("uji.core.scope")
local sys = require("uji.sys")
local wait = require("support.wait")

local function source(name, body)
    local path = sandbox.work .. "/" .. name .. ".lua"
    sandbox.write(path, body)
    return plugin.source(path, name)
end

local function has(list, wanted)
    for _, value in ipairs(list) do
        if value == wanted then
            return true
        end
    end
    return false
end

it("undoes a plugin's effects when it unloads", function()
    local seen = {}
    _G.scope_spec_seen = seen
    source(
        "probe",
        [[
        local seen = _G.scope_spec_seen
        uji.on("probe.ping", function() seen[#seen + 1] = "event" end)
        uji.command.add("probe", function() seen[#seen + 1] = "command" end)
        uji.service.provide("probe.value", 7)
        uji.task.spawn(function()
            while true do
                uji.sleep(0.02)
                seen[#seen + 1] = "tick"
            end
        end)
    ]]
    )
    wait.eventually(function()
        return #seen > 0
    end)
    event.emit("probe.ping", {})
    assert.truthy(has(seen, "event"))
    assert.truthy(has(seen, "tick"))
    assert.truthy(has(require("uji.core.command").list(), "probe"))
    assert.equal(7, uji.service.get("probe.value"))
    assert.is_true(plugin.unload("probe"))
    assert.is_nil(uji.service.get("probe.value"))
    assert.is_false(has(require("uji.core.command").list(), "probe"))
    local at = #seen
    event.emit("probe.ping", {})
    sys.sleep(0.12)
    assert.equal(at, #seen, "the task and the handler stopped when the plugin unloaded")
    _G.scope_spec_seen = nil
end)

it("runs components only while their injected services exist", function()
    local log = {}
    _G.scope_spec_log = log
    source(
        "greeter",
        [[
        return {
            inject = { "greeting" },
            setup = function(ctx)
                _G.scope_spec_log[#_G.scope_spec_log + 1] = ctx.greeting
                uji.on("greeter.ping", function()
                    _G.scope_spec_log[#_G.scope_spec_log + 1] = "ping"
                end)
            end,
        }
    ]]
    )
    assert.same({}, log, "a component with a missing service does not run")
    local first = uji.service.provide("greeting", "hi")
    assert.same({ "hi" }, log)
    assert.is_true(uji.service.has("greeting"))
    assert.truthy(has(uji.service.list(), "greeting"))
    event.emit("greeter.ping", {})
    assert.same({ "hi", "ping" }, log)
    first.remove()
    assert.is_false(uji.service.has("greeting"))
    event.emit("greeter.ping", {})
    assert.same({ "hi", "ping" }, log, "the component's own effects went with the service")
    uji.service.provide("greeting", "hello")
    assert.same({ "hi", "ping", "hello" }, log)
    local third = uji.service.provide("greeting", "new")
    assert.same({ "hi", "ping", "hello", "new" }, log, "replacing a service reruns its consumers")
    assert.is_true(plugin.unload("greeter"))
    third.remove()
    local last = uji.service.provide("greeting", "last")
    assert.same({ "hi", "ping", "hello", "new" }, log, "an unloaded plugin has no component left")
    last.remove()
    _G.scope_spec_log = nil
end)

it("reconfigures a component by undoing and redoing its effects", function()
    local log = {}
    _G.scope_spec_log = log
    local handle = source(
        "shout",
        [[
        return uji.plugin.component({
            name = "shout",
            config = { suffix = "!" },
            setup = function(ctx, config)
                _G.scope_spec_log[#_G.scope_spec_log + 1] = "setup:" .. config.suffix
                uji.on("shout.ping", function()
                    _G.scope_spec_log[#_G.scope_spec_log + 1] = "ping:" .. config.suffix
                end)
            end,
        })
    ]]
    )
    assert.same({ "setup:!" }, log)
    event.emit("shout.ping", {})
    assert.same({ "setup:!", "ping:!" }, log)
    handle.reconfigure({ suffix = "?" })
    assert.same({ "setup:!", "ping:!", "setup:?" }, log)
    event.emit("shout.ping", {})
    assert.same({ "setup:!", "ping:!", "setup:?", "ping:?" }, log, "only one handler is left")
    handle.remove()
    event.emit("shout.ping", {})
    assert.same({ "setup:!", "ping:!", "setup:?", "ping:?" }, log)
    plugin.unload("shout")
    _G.scope_spec_log = nil
end)

it("undoes effects added later from a task the plugin started", function()
    local log = {}
    _G.scope_spec_log = log
    source(
        "late",
        [[
        uji.task.spawn(function()
            uji.sleep(0.05)
            uji.on("late.ping", function()
                _G.scope_spec_log[#_G.scope_spec_log + 1] = "ping"
            end)
            _G.scope_spec_log[#_G.scope_spec_log + 1] = "ready"
        end)
    ]]
    )
    wait.eventually(function()
        return #log > 0
    end)
    assert.same({ "ready" }, log)
    event.emit("late.ping", {})
    assert.same({ "ready", "ping" }, log)
    plugin.unload("late")
    event.emit("late.ping", {})
    assert.same({ "ready", "ping" }, log)
    _G.scope_spec_log = nil
end)

it("undoes effects in reverse order and keeps going after a failure", function()
    local order = {}
    local active = scope.new("test")
    scope.push(active)
    scope.record(function()
        order[#order + 1] = "first"
    end)
    scope.record(function()
        order[#order + 1] = "boom"
        error("nope")
    end)
    scope.record(function()
        order[#order + 1] = "last"
    end)
    scope.pop()
    assert.is_true(active:dispose())
    assert.same({ "last", "boom", "first" }, order)
    assert.is_false(active:dispose())
end)
