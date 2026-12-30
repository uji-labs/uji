local class = require("uji.core.class")
local scope = require("uji.core.scope")
local tables = require("uji.core.tables")

local services = {}
local components = {}

local Component = class()

local function report(name, problem)
    local ok, notices = pcall(require, "uji.core.notices")
    if ok then
        notices.push(name .. ": " .. tostring(problem))
    end
end

function Component:init(spec, owner)
    self.name = spec.name or "component"
    self.inject = spec.inject or {}
    self.setup = spec.setup
    self.config = spec.config
    self.owner = owner
    self.active = nil
    self.removed = false
end

function Component:satisfied()
    for _, name in ipairs(self.inject) do
        if services[name] == nil then
            return false
        end
    end
    return true
end

function Component:activate()
    if self.active or self.removed or not self:satisfied() then
        return false
    end
    local active
    if self.owner and not self.owner.closed then
        active = self.owner:child(self.name)
    else
        active = scope.new(self.name)
    end
    self.active = active
    local outcome = scope.run(active, self.setup, active, self.config)
    if not outcome[1] then
        self.active = nil
        active:dispose()
        report(self.name, outcome[2])
        return false
    end
    return true
end

function Component:deactivate()
    local active = self.active
    if not active then
        return false
    end
    self.active = nil
    return active:dispose()
end

function Component:reconfigure(config)
    if self.removed then
        error("this component has been removed", 2)
    end
    self.config = config
    if self.active then
        self:deactivate()
        self:activate()
    end
    return self
end

function Component:remove()
    if self.removed then
        return false
    end
    self.removed = true
    self:deactivate()
    for index = #components, 1, -1 do
        if components[index] == self then
            table.remove(components, index)
            break
        end
    end
    return true
end

local function notify(name)
    for _, component in ipairs(tables.copy(components)) do
        if not component.removed then
            local touched = false
            for _, injected in ipairs(component.inject) do
                if injected == name then
                    touched = true
                    break
                end
            end
            if touched then
                component:deactivate()
                component:activate()
            end
        end
    end
end

local M = { Component = Component }

function M.provide(name, value)
    if type(name) ~= "string" or name == "" then
        error("uji.service.provide needs a service name", 2)
    end
    local token = {}
    local record = { value = value, token = token }
    services[name] = record
    scope.record(function()
        M.revoke(name, token)
    end)
    notify(name)
    return {
        remove = function()
            return M.revoke(name, token)
        end,
    }
end

function M.revoke(name, token)
    local found = services[name]
    if not found or (token and found.token ~= token) then
        return false
    end
    services[name] = nil
    notify(name)
    return true
end

function M.get(name)
    local found = services[name]
    return found and found.value
end

function M.has(name)
    return services[name] ~= nil
end

function M.list()
    local names = {}
    for name in pairs(services) do
        names[#names + 1] = name
    end
    table.sort(names)
    return names
end

function M.component(spec, owner)
    if type(spec) ~= "table" or type(spec.setup) ~= "function" then
        error("uji.plugin.component needs a table with a setup function", 2)
    end
    if spec.inject ~= nil and type(spec.inject) ~= "table" then
        error("inject must be a list of service names", 2)
    end
    local component = Component(spec, owner or scope.current())
    components[#components + 1] = component
    if component.owner then
        component.owner:effect(function()
            component:remove()
        end)
    end
    component:activate()
    return {
        name = component.name,
        remove = function()
            return component:remove()
        end,
        reconfigure = function(config)
            component:reconfigure(config)
        end,
    }
end

return M
