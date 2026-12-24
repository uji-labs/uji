local sys = require("uji.sys")

local OPEN = "<suggestions>"
local CLOSE = "</suggestions>"
local MAX_ITEMS = 3
local MAX_ITEM = 120

local M = { OPEN = OPEN, CLOSE = CLOSE, MAX_ITEMS = MAX_ITEMS }

local function clip(value, max)
    local count = 0
    for at in value:gmatch("()[^\128-\191]") do
        count = count + 1
        if count > max then
            return value:sub(1, at - 1):gsub("%s+$", "")
        end
    end
    return value
end

local function item(line)
    local value = line:gsub("\r$", ""):match("^%s*(.-)%s*$")
    value = value:gsub("^[%-%*%+•]%s+", "")
    value = value:gsub("^%d+[%.)%]]%s+", "")
    value = value:gsub("^[\"'`]+", ""):gsub("[\"'`]+$", "")
    value = value:match("^%s*(.-)%s*$")
    if value == "" then
        return nil
    end
    return clip(value, MAX_ITEM)
end

local function listed(body)
    local items = {}
    for line in body:gmatch("[^\n]+") do
        local found = item(line)
        if found then
            items[#items + 1] = found
            if #items >= MAX_ITEMS then
                break
            end
        end
    end
    return items
end

function M.instruction()
    return table.concat({
        "# Next suggestions",
        "",
        "Every reply MUST end with a suggestions block in exactly this format:",
        "",
        OPEN,
        "- first short next message the user could send",
        "- second short next message the user could send",
        CLOSE,
        "",
        "Write two or three short messages in the user's voice. Never skip this block, even for short replies. Put nothing after "
            .. CLOSE
            .. ".",
    }, "\n")
end

function M.split(text)
    if type(text) ~= "string" then
        return text, nil
    end
    local block
    for _, event in ipairs(sys.markdown(text)) do
        if event[1] == "suggestions" then
            block = event
        end
    end
    if not block then
        return text, nil
    end
    local items = listed(block[2])
    if #items == 0 then
        return text, nil
    end
    local clean = text:sub(1, block[4] - 1):gsub("%s+$", "")
    local rest = text:sub(block[5] + 1):match("^%s*(.-)%s*$")
    if rest ~= "" then
        clean = clean == "" and rest or (clean .. "\n\n" .. rest)
    end
    return clean, items
end

return M
