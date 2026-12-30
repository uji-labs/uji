local scope = require("uji.core.scope")
local service = require("uji.core.service")
local tables = require("uji.core.tables")
local task = require("uji.core.task")

local WARNING_SECONDS = 6

local M = {
    stack = {},
    loaded = {},
    order = {},
    registries = setmetatable({}, { __mode = "k" }),
    cleanups = {},
    deprecations = {},
    scopes = {},
}

function M.current()
    return M.stack[#M.stack]
end

function M.track(registry)
    M.registries[registry] = true
    return registry
end

function M.declared(name, value)
    if type(value) ~= "table" or not value.deprecated or M.deprecations[name] ~= nil then
        return
    end
    local reason = type(value.deprecated) == "string" and value.deprecated or ""
    M.deprecations[name] = reason
    local said = name .. " is deprecated"
    if reason ~= "" then
        said = said .. ": " .. reason
    end
    require("uji.core.notices").push(said, WARNING_SECONDS, "warning")
end

function M.deprecation(name)
    return M.deprecations[name]
end

function M.on_unload(cleanup)
    local owner = M.current()
    if owner then
        M.cleanups[owner] = M.cleanups[owner] or {}
        table.insert(M.cleanups[owner], cleanup)
    end
end

local function component_of(name, declared)
    if type(declared) ~= "table" or type(declared.setup) ~= "function" then
        return nil
    end
    local spec = tables.copy(declared)
    spec.name = spec.name or name
    return spec
end

function M.run(name, path, fn, ...)
    if not M.loaded[name] then
        M.order[#M.order + 1] = name
    end
    M.loaded[name] = { name = name, path = path }
    local parent = scope.current()
    local active = parent and parent:child(name) or scope.new(name)
    M.scopes[name] = active
    M.stack[#M.stack + 1] = name
    local results = scope.run(active, fn, ...)
    M.stack[#M.stack] = nil
    if not results[1] then
        active:dispose()
        M.scopes[name] = nil
        error(results[2], 0)
    end
    M.declared(name, results[2])
    local declared = component_of(name, results[2])
    if declared then
        results[2] = service.component(declared, active)
    end
    return task.unpack(results, 2)
end

function M.source(path, name)
    local chunk, err = loadfile(path)
    if not chunk then
        error(err, 0)
    end
    return M.run(name or path, path, chunk)
end

function M.list()
    local out = {}
    for _, name in ipairs(M.order) do
        if M.loaded[name] then
            out[#out + 1] = M.loaded[name]
        end
    end
    return out
end

function M.unload(name)
    if not M.loaded[name] then
        return false
    end
    local active = M.scopes[name]
    M.scopes[name] = nil
    if active then
        active:dispose()
    end
    for registry in pairs(M.registries) do
        registry:drop_owner(name)
    end
    for _, cleanup in ipairs(M.cleanups[name] or {}) do
        pcall(cleanup)
    end
    M.cleanups[name] = nil
    M.deprecations[name] = nil
    M.loaded[name] = nil
    return true
end

function M.reload(name)
    local found = M.loaded[name]
    if not found or not found.path then
        return false
    end
    M.unload(name)
    M.source(found.path, name)
    return true
end

return M
