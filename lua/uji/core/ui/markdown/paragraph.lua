local ito = require("ito")

return ito.view(function(props)
    local ctx = ito.theme()
    local row = { ito.Spacer():width(props.indent) }
    if props.quote then
        row[#row + 1] = ito.Text(ctx.symbols.quote):repeating():padding({ trailing = 1 })
    end
    if props.marker then
        row[#row + 1] = ito.Text(props.marker):padding({ trailing = 1 })
    end
    row[#row + 1] = ito.Text(props.tokens):wrap():grow()
    return ito.HStack(row)
end)
