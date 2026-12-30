local list = require("uji.utils.list")
local scope = require("uji.core.scope")
local sys = require("uji.sys")

local M = {}

local function pack(...)
    return { n = select("#", ...), ... }
end

M.pack = pack
M.unpack = function(values, from)
    return table.unpack(values, from or 1, values.n)
end

local contexts = setmetatable({}, { __mode = "k" })
local scopes = setmetatable({}, { __mode = "k" })

function M.ctx()
    return contexts[coroutine.running()] or {}
end

scope.reader(function()
    return scopes[coroutine.running()]
end)

local function inherit(fn, ctx)
    ctx = ctx or contexts[coroutine.running()]
    local active = scope.current()
    if not ctx and not active then
        return fn
    end
    return function(...)
        local current = coroutine.running()
        if ctx then
            contexts[current] = ctx
        end
        if active then
            scopes[current] = active
        end
        return fn(...)
    end
end

local function launch(ctx, fn, ...)
    local active = scope.current()
    local task = sys.task.spawn(inherit(fn, ctx), ...)
    if active then
        active:effect(function()
            task:cancel()
        end)
    end
    return task
end

function M.spawn(fn, ...)
    return launch(nil, fn, ...)
end

function M.spawn_in(ctx, fn, ...)
    return launch(ctx, fn, ...)
end

function M.schedule(fn, ...)
    local args = pack(...)
    local active = scope.current()
    local run = inherit(function()
        fn(table.unpack(args, 1, args.n))
    end)
    local function start()
        if active and active.closed then
            return
        end
        local task = sys.task.spawn(run)
        if active then
            active:effect(function()
                task:cancel()
            end)
        end
        return task
    end
    if M.held then
        M.held[#M.held + 1] = start
        return
    end
    start()
end

function M.hold()
    M.held = M.held or {}
end

function M.release()
    local held = M.held or {}
    M.held = nil
    for _, start in ipairs(held) do
        start()
    end
end

function M.defer(seconds, fn, ...)
    local args = pack(...)
    local task = launch(nil, function()
        sys.sleep(seconds)
        fn(table.unpack(args, 1, args.n))
    end)
    return function()
        task:cancel()
    end
end

local function guarded(fn)
    local run = inherit(fn)
    return function()
        return pack(pcall(run))
    end
end

local function settle(outcome)
    if not outcome[1] then
        error(outcome[2], 0)
    end
    return table.unpack(outcome, 2, outcome.n)
end

function M.race(...)
    local racers = list.mapped({ ... }, guarded)
    local index, outcome = sys.task.race(table.unpack(racers))
    return index, settle(outcome)
end

function M.timeout(seconds, fn)
    if not seconds then
        return true, fn()
    end
    local finished, outcome = sys.task.timeout(seconds, guarded(fn))
    if not finished then
        return false
    end
    return true, settle(outcome)
end

function M.sequence()
    local last, queued = nil, 0
    local function busy()
        return queued > 0
    end
    local function run(fn)
        local before, done = last, sys.promise()
        last, queued = done, queued + 1
        launch(nil, function()
            if before then
                before:await()
            end
            local ok, err = pcall(fn)
            queued = queued - 1
            done:resolve()
            if not ok then
                error(err, 0)
            end
        end)
    end
    return run, busy
end

function M.callback(run)
    return function(...)
        local count = select("#", ...)
        local last = count > 0 and select(count, ...) or nil
        if type(last) ~= "function" then
            return run(...)
        end
        local args = pack(...)
        args.n = count - 1
        local task = launch(nil, function()
            last(run(table.unpack(args, 1, args.n)))
        end)
        return function()
            task:cancel()
        end
    end
end

return M
