local NEWLINE = 10

local M = {}

local function masked(ctx, text)
    return (text:gsub("[\1-\127\194-\244][\128-\191]*", ctx.symbols.mask))
end

function M.spans(ctx, field, styles)
    local text = field.text
    local before, covered, rest
    if field.cursor >= #text then
        before, rest = text, ""
    else
        before = text:sub(1, field.cursor)
        local at = field.cursor + 1
        local first = text:byte(at)
        if first and first ~= NEWLINE then
            local stop = at
            while true do
                local byte = text:byte(stop + 1)
                if not byte or byte < 128 or byte > 191 then
                    break
                end
                stop = stop + 1
            end
            covered = text:sub(at, stop)
            at = stop + 1
        end
        rest = text:sub(at)
    end
    if field.hidden then
        before, covered, rest = masked(ctx, before), ctx.symbols.mask, masked(ctx, rest)
    elseif not covered then
        covered = " "
    end
    return { { before, styles.text }, { covered, styles.cursor, cursor = true }, { rest, styles.text } }
end

return M
