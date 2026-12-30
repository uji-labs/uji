local auth = require("uji.core.auth")
local catalog = require("uji.core.catalog")
local context = require("uji.core.context")
local event = require("uji.core.event")
local images = require("uji.core.images")
local ito = require("ito")
local sys = require("uji.sys")
local task = require("uji.core.task")
local tokens = require("uji.core.agent.tokens")

local DEFAULT_MAX_OUTPUT = 8192
local NOT_CONFIGURED = "no provider is configured - run /login to set one up"
local HEADROOM_DIVISOR = 6
local OVERFLOW = {
    "maximum context length",
    "context_length",
    "context length",
    "prompt is too long",
    "input token count",
    "too many tokens",
    "exceeds the maximum number of tokens",
}

local RANK = {}
for index, name in ipairs(catalog.EFFORTS) do
    RANK[name] = index
end

local M = {
    EFFORTS = catalog.EFFORTS,
    DEFAULT_MAX_OUTPUT = DEFAULT_MAX_OUTPUT,
    current = { id = "", model = "", efforts = {}, reasoning = false, caches = false },
}

function M.nearest(efforts, wanted)
    local rank = RANK[wanted]
    if not rank then
        return nil
    end
    local below, above
    for _, name in ipairs(efforts) do
        local at = RANK[name]
        if at == rank then
            return name
        elseif at > rank and (not above or at < RANK[above]) then
            above = name
        elseif at < rank and (not below or at > RANK[below]) then
            below = name
        end
    end
    return above or below
end

function M.attach(store)
    M.store = store
end

function M.setting(key)
    return M.store and M.store:setting(key)
end

function M.set_setting(key, value)
    if M.store then
        M.store:set_setting(key, value)
    end
end

function M.resolve(choice)
    choice = choice or {}
    local saved = M.setting("llm.provider") or ""
    local id = choice.provider or saved
    local provider = catalog.get(id)
    local stored = M.setting("llm.model." .. id) or (id == saved and M.setting("llm.model") or nil)
    local model = choice.model or provider and provider:usable_model(stored) or stored or ""
    local base_url = id == saved and M.setting("llm.base_url") or nil
    if base_url == "" then
        base_url = nil
    end
    if not base_url and provider and provider.base_url ~= "" then
        base_url = provider.base_url
    end
    local efforts = provider and provider:efforts(model) or {}
    local effort = M.nearest(efforts, choice.effort or M.setting("llm.effort") or "off")
    M.current = {
        id = id,
        provider = provider,
        name = provider and provider.name or (id ~= "" and id or nil),
        model = model,
        base_url = base_url,
        effort = effort,
        efforts = efforts,
        reasoning = #efforts > 0,
        caches = provider ~= nil and provider:caches(model),
        choice = choice,
        loaded = provider == nil or provider.state == catalog.STATE.LOADED,
    }
    event.emit("model_changed", { provider = id, model = model })
    event.emit("status_changed", {})
    if not M.current.loaded then
        task.spawn(M.load)
    end
    return M.current
end

function M.load()
    local current = M.current
    if not current.loaded and current.provider:load() == catalog.STATE.LOADED and M.current == current then
        M.resolve(current.choice)
    end
    return M.current
end

function M.remember(provider_id, model)
    M.set_setting("llm.model", model)
    M.set_setting("llm.model." .. provider_id, model)
end

function M.model_for(provider)
    return provider:usable_model(M.setting("llm.model." .. provider.id))
end

function M.max_output()
    local current = M.current
    local entry = current.provider and current.provider:model(current.model)
    return entry and entry.output or DEFAULT_MAX_OUTPUT
end

local function measured()
    local current = M.current
    return current.provider and current.provider:budget(current.model)
end

function M.budget()
    local budget = measured()
    if not budget then
        return nil
    end
    if context.compaction.reserve then
        budget.reserve = math.min(context.compaction.reserve, budget.window)
    end
    return budget
end

function M.usable(budget)
    return math.max(budget.window - budget.reserve, 0)
end

function M.window()
    local budget = measured()
    return budget and budget.window
end

local function text_only(current)
    return "llm.images." .. current.id .. "/" .. current.model
end

function M.images()
    local current = M.current
    local declared = current.provider and current.provider:images(current.model)
    if declared ~= nil then
        return declared
    end
    if M.setting(text_only(current)) == "no" then
        return false
    end
    return nil
end

function M.retention()
    return M.current.caches and context.cache or "off"
end

function M.overflow(failure)
    if type(failure) ~= "table" or failure.kind ~= "http" then
        return false
    end
    if failure.status ~= 400 and failure.status ~= 413 then
        return false
    end
    if type(failure.message) ~= "string" then
        return false
    end
    local message = failure.message:lower()
    for _, pattern in ipairs(OVERFLOW) do
        if message:find(pattern, 1, true) then
            return true
        end
    end
    return false
end

local OVERHEADS = setmetatable({}, { __mode = "k" })

local function overhead(request)
    local count = tokens.estimate(request.system or "")
    local tools = request.tools
    if tools and #tools > 0 then
        local extra = OVERHEADS[tools]
        if extra == nil then
            extra = tokens.estimate(sys.json.encode(tools))
            OVERHEADS[tools] = extra
        end
        count = count + extra
    end
    return count
end

function M.call(stream, request, reply)
    local promise = sys.promise()
    local handler = {
        text = reply and reply.text or function() end,
        reasoning = reply and reply.reasoning or function() end,
        done = function(answer)
            promise:resolve(answer)
        end,
        fail = function(failure)
            promise:resolve(nil, failure)
        end,
    }
    local ok, first, second = pcall(stream, request, handler)
    if not ok then
        return nil, { kind = "provider", message = sys.message(first) }
    end
    if type(first) == "table" then
        return first
    end
    if first == nil and type(second) == "table" then
        return nil, second
    end
    return promise:await()
end

function M.stream(request, reply)
    local current = M.load()
    local provider = current.provider
    if current.id == "" or not provider then
        return nil, { kind = "provider", message = NOT_CONFIGURED }
    end
    local api = provider.api
    if type(api) ~= "table" or type(api.stream) ~= "function" then
        local name = provider.name or provider.id
        return nil, { kind = "provider", message = name .. " does not answer chat" }
    end
    local credentials, missing = auth.resolve(provider)
    if not credentials then
        return nil, missing
    end
    request.model = request.model or current.model
    request.ctx = task.ctx()
    request.provider = { id = provider.id, base_url = current.base_url or "" }
    local session = request.ctx.session
    local budget = measured()
    local lowered
    if session and budget and not request.standalone then
        local prompt = session:used_tokens() + overhead(request)
        local room = math.max(budget.window - prompt - math.floor(prompt / HEADROOM_DIVISOR), 1)
        local wanted = request.max_output or room
        request.max_output = math.min(wanted, room)
        if request.max_output < wanted then
            lowered = request.max_output
        end
    end
    if request.reasoning == nil then
        request.reasoning = current.reasoning
    end
    request.auth = credentials
    local accepts = M.images()
    local messages = request.messages
    request.messages = images.prepare(messages, accepts)
    local function stream(...)
        return api:stream(...)
    end
    local function annotate(answer, failure)
        if answer and answer.hit_limit and lowered then
            answer.lowered = lowered
        end
        return answer, failure
    end

    local answer, failure = M.call(stream, request, reply)
    if answer or accepts ~= nil or not images.present(request.messages) or not images.refused(failure) then
        return annotate(answer, failure)
    end
    request.messages = images.prepare(messages, false)
    answer, failure = M.call(stream, request, reply)
    if answer then
        M.set_setting(text_only(current), "no")
    end
    return annotate(answer, failure)
end

function M.generate(opts)
    local max_output = math.min(DEFAULT_MAX_OUTPUT, M.max_output())
    local window = M.window()
    if window then
        local prompt = tokens.estimate(opts.system or "")
        for _, message in ipairs(opts.messages or {}) do
            prompt = prompt + tokens.weigh(message)
        end
        max_output = math.min(max_output, math.max(window - prompt - math.floor(prompt / HEADROOM_DIVISOR), 1))
    end
    return M.stream({
        model = M.current.model,
        system = opts.system,
        messages = opts.messages,
        tools = {},
        effort = M.nearest(M.current.efforts, "off"),
        max_output = max_output,
        cache = "off",
        standalone = opts.standalone,
    })
end

return ito.observable(M)
