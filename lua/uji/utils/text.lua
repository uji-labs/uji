local M = {}

function M.count(number, word)
    return number .. " " .. word .. (number == 1 and "" or "s")
end

function M.chars(value)
    if not value then
        return 0
    end
    if not value:find("[\128-\255]") then
        return #value
    end
    local count = 0
    for index = 1, #value do
        local byte = value:byte(index)
        if byte < 128 or byte >= 192 then
            count = count + 1
        end
    end
    return count
end

function M.line_count(value)
    if value == "" then
        return 0
    end
    local count, at = 0, 1
    while true do
        local found = value:find("\n", at, true)
        if not found then
            break
        end
        count = count + 1
        at = found + 1
    end
    if value:byte(-1) ~= 10 then
        return count + 1
    end
    return count
end

return M
