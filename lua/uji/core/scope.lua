local class = require("uji.core.class")

local Scope = class()

local stack = {}
local readers = {}

local function pack(...)
    return { n = select("#", ...), ... }
end

Scope.__index = function(_, key)
    local method = rawget(Scope, key)
    if method ~= nil then
        return method
    end
    if type(key) == "string" then
        return require("uji.core.service").get(key)
    end
end

local function report(problem)
    local ok, notices = pcall(require, "uji.core.notices")
    if ok then
        notices.push("could not undo an effect: " .. tostring(problem))
    end
end

function Scope:init(name, parent)
    self.name = name
    self.parent = parent
    self.effects = {}
    self.children = {}
    self.closed = false
end

function Scope:effect(inverse)
    if type(inverse) ~= "function" then
        error("a scope effect needs a function that undoes it", 2)
    end
    if self.closed then
        pcall(inverse)
        return inverse
    end
    self.effects[#self.effects + 1] = inverse
    return inverse
end

function Scope:child(name)
    local child = Scope(name, self)
    self.children[#self.children + 1] = child
    return child
end

function Scope:service(name)
    return require("uji.core.service").get(name)
end

function Scope:dispose()
    if self.closed then
        return false
    end
    self.closed = true
    local children = self.children
    self.children = {}
    for index = #children, 1, -1 do
        children[index]:dispose()
    end
    local effects = self.effects
    self.effects = {}
    for index = #effects, 1, -1 do
        local ok, err = pcall(effects[index])
        if not ok then
            report(err)
        end
    end
    local parent = self.parent
    if parent then
        for index = #parent.children, 1, -1 do
            if parent.children[index] == self then
                table.remove(parent.children, index)
                break
            end
        end
    end
    return true
end

local M = { Scope = Scope }

function M.new(name, parent)
    return Scope(name, parent)
end

function M.current()
    local active = stack[#stack]
    if active then
        return active
    end
    for _, read in ipairs(readers) do
        local found = read()
        if found then
            return found
        end
    end
end

function M.reader(read)
    readers[#readers + 1] = read
end

function M.push(active)
    stack[#stack + 1] = active
end

function M.pop()
    stack[#stack] = nil
end

function M.run(active, fn, ...)
    stack[#stack + 1] = active
    local results = pack(pcall(fn, ...))
    stack[#stack] = nil
    return results
end

function M.record(inverse)
    local active = M.current()
    if active then
        active:effect(inverse)
    end
end

return M
