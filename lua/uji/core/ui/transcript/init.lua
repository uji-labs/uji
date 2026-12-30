local app = require("uji.core.app")
local event = require("uji.core.event")
local Footer = require("uji.core.ui.transcript.footer")
local host = require("uji.core.ui.host")
local ito = require("ito")
local Jump = require("uji.core.ui.transcript.jump")
local list = require("uji.utils.list")
local Live = require("uji.core.ui.transcript.live")
local Message = require("uji.core.ui.transcript.message")

local LIVE = {}

local ANSWERS = setmetatable({}, { __mode = "k" })

local function opens_group(message)
    local calls = message.type == "assistant" and message.tool_calls
    return message.type == "tool" or (calls and #calls > 0) or false
end

local function before(entries, index)
    for at = index - 1, 1, -1 do
        local message = entries[at].message
        if message.type ~= "context" then
            return message
        end
    end
end

local function identity(item)
    return item == LIVE and LIVE or item.id
end

local function answers(entries, index)
    local calls = entries[index].message.tool_calls
    if not calls or #calls == 0 then
        return nil
    end
    local cached = ANSWERS[entries]
    if not cached then
        cached = {}
        ANSWERS[entries] = cached
    end
    local found = cached[index]
    if found ~= nil then
        return found or nil
    end
    local last = index
    while entries[last + 1] and entries[last + 1].message.type ~= "assistant" and entries[last + 1].message.type ~= "user" do
        last = last + 1
    end
    local span, at = last - index, 0
    local listed = list.mapped(calls, function(call)
        for step = 1, span do
            local entry = entries[index + 1 + (at + step - 1) % span]
            if entry.message.type == "tool" and entry.message.tool_call_id == call.id then
                at = (at + step) % span
                return entry
            end
        end
        return false
    end)
    cached[index] = listed
    return listed
end

local function claimed(entries, index)
    local id = entries[index].message.tool_call_id
    for at = index - 1, 1, -1 do
        local message = entries[at].message
        if message.type == "assistant" then
            if message.tool_calls then
                for _, call in ipairs(message.tool_calls) do
                    if call.id == id then
                        return true
                    end
                end
            end
            return false
        elseif message.type == "user" then
            return false
        end
    end
    return false
end

return ito.view(function()
    local ui = host.Host.current
    local ctx = ito.theme()
    local live = ito.remember(function()
        return Live()
    end)
    local expanded = ito.state({})
    local session = app.session
    local function older()
        return session ~= nil and session:older()
    end
    local entries = session and session:entries() or {}
    local items = list.appended(entries, LIVE)
    local function row(item, index)
        if item == LIVE then
            return ito.Group(live:items(ui, ctx, before(entries, index) ~= nil))
        end
        local message = item.message
        if message.type == "context" or (message.type == "tool" and claimed(entries, index)) then
            return nil
        end
        local previous = before(entries, index)
        return Message({
            message = message,
            id = item.id,
            answers = answers(entries, index),
            gap = previous and not (opens_group(previous) and message.type == "tool") and ctx.limits.message_gap or 0,
            thinking = ui.theme.show_thinking,
            custom = event.has("render_message"),
            open = expanded,
        })
    end
    return ito.VStack({
        ito.LazyVStack(items, row):item_id(identity):state(ui.scroll):footer(Footer()):more(older):grow(),
        ito.Spacer():height(ctx.limits.bottom_gap),
    }):overlay(
        ito.SubcomposeLayout(function()
            if ui.scroll.following then
                return nil
            end
            return ito.HStack({
                ito.Spacer(),
                Jump({
                    follow = function()
                        ui.scroll:to_end()
                    end,
                }),
                ito.Spacer(),
            })
        end),
        ito.Alignment.bottom
    )
end)
