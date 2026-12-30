local host = require("uji.core.ui.host")
local ito = require("ito")
local typed = require("uji.core.ui.typed")

return ito.view(function()
    local ui = host.Host.current
    local ctx = ito.theme()
    local styles = ctx.styles
    local line = ui.composer.line
    local composing = ui:composing()
    local around = ctx.limits.input_rows + 1
    local anchor = composing and line.cursor or 0
    local from = ito.text.line_start(line.text, anchor, around)
    local to = ito.text.line_end(line.text, anchor, around)
    local near = from == 0 and to == #line.text and line.text or line.text:sub(from + 1, to)
    local shown = { { near } }
    if composing then
        shown = typed.spans(ctx, { text = near, cursor = line.cursor - from }, { text = styles.input, cursor = styles.cursor })
        local ghost = ui:ghost()
        if ghost then
            shown[#shown + 1] = { ghost, styles.suggestion }
        end
    end
    return ito.HStack({
        ito.Text(ctx.symbols.input):style(styles.accent):repeating(),
        ito.Text(shown):style(styles.input):wrap():grow():max_height(ctx.limits.input_rows),
    }):spacing(1)
end)
