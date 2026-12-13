local OpenAI = uji.api.openai

local Zai = uji.class(OpenAI)

function Zai:efforts()
    return { "off", "high" }
end

function Zai:thinking(body, request)
    body.thinking = { type = request.effort == "off" and "disabled" or "enabled" }
end

uji.provider.add({
    id = "zai",
    name = "Z.ai",
    api = Zai(),
    base_url = "https://api.z.ai/api/coding/paas/v4",
    auth_env = { "ZAI_API_KEY" },
    models = {
        { id = "glm-4-32b-0414-128k", context = 128000, output = 16384, images = false },
        { id = "glm-4.5", context = 131072, output = 98304, reasoning = true, images = false },
        { id = "glm-4.5-air", context = 131072, output = 98304, reasoning = true, images = false },
        { id = "glm-4.5-flash", context = 131072, output = 98304, reasoning = true, images = false },
        { id = "glm-4.5v", context = 64000, output = 16384, reasoning = true, images = true },
        { id = "glm-4.6", context = 202752, output = 131072, reasoning = true, images = false },
        { id = "glm-4.6v", context = 131072, output = 32768, reasoning = true, images = true },
        { id = "glm-4.6v-flash", context = 131072, output = 32768, reasoning = true, images = true },
        { id = "glm-4.7", context = 202752, output = 131072, reasoning = true, images = false },
        { id = "glm-4.7-flash", context = 202752, output = 131072, reasoning = true, images = false },
        { id = "glm-4.7-flashx", context = 202752, output = 131072, reasoning = true, images = false },
        { id = "glm-5", context = 202752, output = 131072, reasoning = true, images = false },
        { id = "glm-5-turbo", context = 202752, output = 131072, reasoning = true, images = false },
        { id = "glm-5.1", context = 202752, output = 131072, reasoning = true, images = false },
        { id = "glm-5.2", context = 1000000, output = 131072, reasoning = true, images = false },
        { id = "glm-5.3", context = 1000000, output = 131072, reasoning = true, images = false },
        { id = "glm-5.3-flash", context = 1000000, output = 131072, reasoning = true, images = true },
        { id = "glm-5.3-flashx", context = 1000000, output = 131072, reasoning = true, images = true },
        {
            id = "glm-5.3-flashx-legal",
            context = 1000000,
            output = 131072,
            reasoning = true,
            images = true,
            efforts = { "low", "high", "max" },
        },
        { id = "glm-5.4", context = 1000000, output = 131072, reasoning = true, images = true, efforts = { "low", "high", "max" } },
        { id = "glm-5v-turbo", context = 202752, output = 131072, reasoning = true, images = true },
    },
})
