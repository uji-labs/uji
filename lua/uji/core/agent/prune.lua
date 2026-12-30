local THRESHOLD = 8192
local HEAD = 4096
local TAIL = 1024
local MARKER = "\n\n[... tool result middle pruned ...]\n\n"

local M = { THRESHOLD = THRESHOLD, HEAD = HEAD, TAIL = TAIL, MARKER = MARKER }

local function count(text)
    local _, total = text:gsub("[^\128-\191]", "")
    return total
end

local function after(text, wanted)
    local seen = 0
    for at in text:gmatch("()[^\128-\191]") do
        seen = seen + 1
        if seen > wanted then
            return at - 1
        end
    end
    return #text
end

function M.content(text)
    if type(text) ~= "string" then
        return nil
    end
    local total = count(text)
    if total <= THRESHOLD then
        return nil
    end
    local head = text:sub(1, after(text, HEAD))
    local tail = text:sub(after(text, total - TAIL) + 1)
    return head .. MARKER .. tail
end

return M
