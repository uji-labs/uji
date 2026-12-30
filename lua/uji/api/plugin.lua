local plugin = require("uji.core.plugin")
local service = require("uji.core.service")

uji.plugin = {
    list = plugin.list,
    unload = plugin.unload,
    reload = plugin.reload,
    component = service.component,
}
