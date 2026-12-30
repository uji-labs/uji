local agent = require("support.agent")
local app = require("uji.core.app")
local list = require("uji.utils.list")
local sandbox = require("support.sandbox")
local screen = require("support.ui")
local server = require("support.server")
local sys = require("uji.sys")
local ui = require("uji.core.ui")
local wait = require("support.wait")

local function run(url, opts)
    sandbox.file("notes.txt", "alpha\nline two\ngamma\n")
    opts = opts or {}
    opts.url = url
    return agent.run(opts)
end

local function read_notes()
    return server.tool_calls(0, { { "read_file", '{"path":"notes.txt"}' } })
end

local function compacted(mock)
    for _, request in ipairs(mock.requests) do
        if server.summarising(request) then
            return true
        end
    end
    return false
end

-- A model that takes its time over the summary, so a test can look at uji
-- while the compaction is in flight.
local function summarising(seconds)
    local mock = agent.serve(function()
        return server.text("done")
    end, { summary = seconds or 0.5 })
    agent.provider(mock.url, 4000)
    uji.model.use({ provider = "test", model = "m" })
    return mock
end

local function seeded()
    for turn = 0, 5 do
        app.session:append({ type = "user", text = "question " .. turn })
        app.session:append({ type = "assistant", text = string.rep("answer ", 400) })
    end
end

it("retries a failed request until it succeeds", function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.status(500, "boom")
        elseif round == 1 then
            return server.status(429, '{"error":"slow"}', { { "retry-after", "1" } })
        elseif round == 2 then
            return read_notes()
        end
        return server.text("done")
    end)
    agent.allow_all()
    local notices = {}
    uji.on("notice", function(notice)
        notices[#notices + 1] = notice.text
    end)
    local messages = run(mock.url)
    assert.equal(4, #mock:turns())
    assert.equal(1, notices[1]:find("request failed (http: 500: boom), retrying in ", 1, true))
    assert.equal('request failed (http: 429: {"error":"slow"}), retrying in 1s (2/5)', notices[2])
    assert.same({ "    1| alpha\n    2| line two\n    3| gamma\n" }, agent.tool_results(messages))
    assert.equal("done", agent.last_answer(messages))
end)

it("answers malformed arguments and unknown tools without running them", { timeout = 10 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, {
                { "read_file", "[1,2]" },
                { "read_file", "null" },
                { "read_file", '"s"' },
                { "read_file", "" },
                { "read_file", " 7 " },
                { "nope", "{}" },
            })
        end
        return server.text("ok")
    end)
    agent.allow_all()
    local function shape(kind)
        return "error: arguments must be a JSON object, got " .. kind .. ". Send a single object matching the tool schema."
    end
    assert.same({
        shape("an array"),
        shape("null"),
        shape("a string"),
        "error: `path` is required and must be a non-empty string",
        shape("a number"),
        "error: unknown tool `nope`. Available tools: ask_user, docs, edit_file, job_output, read_file, run_command, stop_job, write_file.",
    }, agent.tool_results(run(mock.url)))
end)

it("answers arguments that are not JSON instead of ending the turn", { timeout = 10 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "read_file", '{"path": "notes.txt"' } })
        end
        return server.text("ok")
    end)
    agent.allow_all()
    local messages = run(mock.url)
    local problem = agent.tool_results(messages)[1]
    assert.is_true(problem:find("error: arguments are not valid JSON", 1, true) ~= nil, problem)
    assert.equal("ok", agent.last_answer(messages))
end)

it("runs a call whose arguments carry a stray closing character", { timeout = 10 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "read_file", '{"path":"notes.txt"}}' } })
        end
        return server.text("ok")
    end)
    agent.allow_all()
    local messages = run(mock.url)
    assert.same({ "    1| alpha\n    2| line two\n    3| gamma\n" }, agent.tool_results(messages))
    assert.equal("ok", agent.last_answer(messages))
end)

it("keeps a reply the output limit cut off", { timeout = 10 }, function()
    local mock = agent.serve(function()
        return server.text("half of ", "length")
    end)
    agent.allow_all()
    local notices = {}
    uji.on("notice", function(notice)
        notices[#notices + 1] = notice.text
    end)
    local messages = run(mock.url)
    assert.equal(1, #mock:turns())
    assert.equal("half of ", agent.last_answer(messages))
    assert.equal(nil, agent.last_error(messages))
    assert.equal("the reply hit the model's output limit", notices[1])
end)

it("drops a tool call the output limit cut off", { timeout = 10 }, function()
    local mock = agent.serve(function()
        return server.tool_calls(0, { { "read_file", '{"path": "notes.txt"' } }, "length")
    end)
    agent.allow_all()
    local messages = run(mock.url)
    assert.equal(1, #mock:turns())
    assert.same({}, agent.tool_results(messages))
    assert.equal(nil, agent.last_error(messages))
end)

it("compacts and asks again when the window lowered the output cap the reply hit", { timeout = 20 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.text("cut", "length")
        end
        return server.text("done")
    end)
    local history = {}
    for _ = 1, 28 do
        history[#history + 1] = { type = "user", text = string.rep("x", 10000) }
        history[#history + 1] = { type = "assistant", text = string.rep("y", 10000) }
    end
    local messages = agent.run({ url = mock.url, context = 200000, output = 20000, history = history })
    local turns = mock:turns()
    assert.equal(2, #turns)
    assert.is_true(compacted(mock))
    assert.is_true(turns[1].body.max_tokens < 20000, "the first request should have a lowered output cap")
    assert.equal(20000, turns[2].body.max_tokens)
    assert.is_true(turns[2].body.messages[2].content:find("Summary of the earlier part of this conversation:", 1, true) ~= nil)
    assert.equal("done", agent.last_answer(messages))
    assert.equal(nil, agent.last_error(messages))
end)

it("steers a turn with a message sent during it", { timeout = 15 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "run_command", '{"command":"sleep 1"}' } })
        end
        return server.text("done")
    end)
    agent.allow_all()
    uji.on("tool_started", function()
        uji.session.submit("extra")
    end)
    local messages = run(mock.url)
    local turns = mock:turns()
    assert.equal(2, #turns)
    local sent = turns[2].body.messages
    assert.equal("user", sent[#sent].role)
    assert.equal("extra", sent[#sent].content)
    local steered = false
    for _, message in ipairs(messages) do
        steered = steered or (message.type == "user" and message.text == "extra")
    end
    assert.is_true(steered)
    assert.equal("done", agent.last_answer(messages))
end)

it("allows one call and denies the next with the approval keys", { timeout = 15 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, {
                { "edit_file", '{"path":"notes.txt","old_string":"alpha","new_string":"ALPHA"}' },
                { "write_file", '{"path":"x.txt","content":"x"}' },
            })
        end
        return server.text("done")
    end)
    local messages = run(mock.url, { answers = { "y", "n" } })
    assert.same({ "edited notes.txt at line 1", "denied: user denied" }, agent.tool_results(messages))
    assert.equal("done", agent.last_answer(messages))
end)

local function recorded(log, execution)
    return function(name)
        uji.tool.add(name, {
            execution = execution,
            run = function()
                log[#log + 1] = name .. " started"
                sys.sleep(0.1)
                log[#log + 1] = name .. " stopped"
                return name .. " returned"
            end,
        })
    end
end

it("runs two calls at once when neither of them asks to run alone", { timeout = 15 }, function()
    local log = {}
    local add = recorded(log, "parallel")
    add("slow_a")
    add("slow_b")
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "slow_a", "{}" }, { "slow_b", "{}" } })
        end
        return server.text("done")
    end)
    agent.allow_all()
    local messages = run(mock.url)
    assert.same({ "slow_a started", "slow_b started", "slow_a stopped", "slow_b stopped" }, log)
    assert.same({ "slow_a returned", "slow_b returned" }, agent.tool_results(messages))
end)

it("finalizes a sequential call before preparing the next one", function()
    local log = {}
    uji.tool.add("ordered", {
        execution = "sequential",
        resolve = function(args)
            log[#log + 1] = "resolve " .. args.step
            return args
        end,
        display = {
            preview = function(args)
                log[#log + 1] = "preview " .. args.step
                return uji.diff("before", "after", "notes.txt")
            end,
        },
        run = function(args)
            log[#log + 1] = "run " .. args.step
            return args.step
        end,
    })
    uji.on("after_tool", function(result)
        log[#log + 1] = "after " .. result.content
        return result.content .. " finished"
    end)
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "ordered", '{"step":"a"}' }, { "ordered", '{"step":"b"}' } })
        end
        return server.text("done")
    end)
    local results = agent.tool_results(run(mock.url, { answers = { "y", "y" } }))
    assert.same({ "resolve a", "preview a", "run a", "after a", "resolve b", "preview b", "run b", "after b" }, log)
    assert.same({ "a finished", "b finished" }, results)
end)

it("keeps completed parallel results and cancels only unfinished tools on esc", function()
    local stopped, folded = {}, {}
    local release = sys.promise()
    uji.tool.add("unfinished", {
        run = function()
            return function()
                stopped[#stopped + 1] = "unfinished"
            end
        end,
    })
    uji.tool.add("completed", {
        run = function(_, ctx)
            sys.task.spawn(function()
                release:await()
                ctx.done({ text = "kept", summary = "completed summary" })
            end)
            return function()
                stopped[#stopped + 1] = "completed"
            end
        end,
    })
    uji.on("after_tool", function(result)
        folded[#folded + 1] = result.name
        return result.content .. " folded"
    end)
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "unfinished", "{}" }, { "completed", "{}" } })
        end
        return server.text("done")
    end)
    sys.task.spawn(function()
        wait.eventually(function()
            return app.agent.turn and app.agent.turn.cancel_tool.r0c1 ~= nil
        end)
        release:resolve()
        wait.eventually(function()
            local batch = app.agent.turn.loop.batch
            return batch and batch.results[2] and batch.results[2].status == "completed"
        end)
        screen.press("esc")
    end)
    agent.allow_all()
    local messages = run(mock.url)
    assert.same({ "error: interrupted by the user while this tool ran folded", "kept folded" }, agent.tool_results(messages))
    assert.same({ "unfinished" }, stopped)
    assert.same({ "unfinished", "completed" }, folded)
    local results = list.filtered(messages, function(message)
        return message.type == "tool"
    end)
    assert.equal("r0c0", results[1].tool_call_id)
    assert.equal("r0c1", results[2].tool_call_id)
    assert.equal("completed summary", results[2].summary)
end)

it("gives two calls that share an id different ones", function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.events({
                {
                    choices = {
                        {
                            index = 0,
                            delta = {
                                tool_calls = {
                                    {
                                        index = 0,
                                        id = "same",
                                        type = "function",
                                        ["function"] = { name = "read_file", arguments = '{"path":"notes.txt"}' },
                                    },
                                    {
                                        index = 1,
                                        id = "same",
                                        type = "function",
                                        ["function"] = { name = "read_file", arguments = '{"path":"notes.txt","limit":1}' },
                                    },
                                },
                            },
                            finish_reason = uji.json.null,
                        },
                    },
                },
                { choices = { { index = 0, delta = {}, finish_reason = "tool_calls" } } },
            })
        end
        return server.text("done")
    end)
    agent.allow_all()
    local messages = run(mock.url)
    local results = list.filtered(messages, function(message)
        return message.type == "tool"
    end)
    assert.equal(2, #results)
    assert.truthy(results[1].tool_call_id ~= results[2].tool_call_id)
end)

it("compacts a turn that outgrows its window mid turn", { timeout = 20 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "run_command", '{"command":"yes a long line of command output | head -n 2000"}' } })
        end
        return server.text("done")
    end)
    agent.allow_all()
    local messages = run(mock.url, { context = 4000 })
    assert.is_true(compacted(mock))
    local found
    for _, entry in ipairs(app.session:entries()) do
        if entry.message.type == "compaction" then
            found = true
        end
    end
    assert.is_true(found, "the fold a turn makes is written to the session")
    local turns = mock:turns()
    assert.equal(2, #turns)
    local folded = turns[2].body.messages[2].content
    assert.equal(1, folded:find("Summary of the earlier part of this conversation:", 1, true))
    assert.truthy(folded:find("SUMMARY OF EARLIER WORK", 1, true))
    assert.equal("done", agent.last_answer(messages))
end)

it("keeps calling tools until the model answers", { timeout = 90 }, function()
    local mock = agent.serve(function(round)
        if round < 150 then
            return read_notes()
        end
        return server.text("done")
    end)
    agent.allow_all()
    local messages = run(mock.url)
    assert.equal(151, #mock:turns())
    assert.equal("done", agent.last_answer(messages))
end)

it("gives a tool call without an id one", { timeout = 10 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.events({
                {
                    choices = {
                        {
                            index = 0,
                            delta = {
                                tool_calls = {
                                    {
                                        index = 0,
                                        type = "function",
                                        ["function"] = { name = "read_file", arguments = '{"path":"notes.txt"}' },
                                    },
                                },
                            },
                            finish_reason = uji.json.null,
                        },
                    },
                },
                { choices = { { index = 0, delta = {}, finish_reason = "tool_calls" } } },
            })
        end
        return server.text("done")
    end)
    agent.allow_all()
    local called, answered
    for _, message in ipairs(run(mock.url)) do
        if message.type == "assistant" and message.tool_calls and message.tool_calls[1] and not called then
            called = message.tool_calls[1].id
        elseif message.type == "tool" and not answered then
            answered = message.tool_call_id
        end
    end
    assert.equal("call_", called:sub(1, 5))
    assert.is_true(#called > 5)
    assert.equal(called, answered)
end)

it("ends the turn when a running tool is interrupted", { timeout = 20 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "run_command", '{"command":"sleep 30"}' } })
        end
        return server.text("done")
    end)
    agent.allow_all()
    uji.on("tool_started", function()
        uji.defer(0.5, uji.session.interrupt)
    end)
    local started = uji.os.clock()
    local messages = run(mock.url)
    assert.is_true(uji.os.clock() - started < 10)
    assert.same({ "error: interrupted by the user while this tool ran" }, agent.tool_results(messages))
    assert.equal("interrupted", agent.last_error(messages))
    assert.equal(1, #mock:turns())
end)

it("answers the calls a failed turn left open", function()
    local session = app.session
    local call = { id = "c1", name = "run_command", arguments = "{}" }
    session:append({ type = "user", text = "go" })
    session:append({ type = "assistant", text = "", tool_calls = { call } })
    app.agent.turn = { calls = { call }, answered = {}, running = {}, cancel_tool = {} }
    app.agent:failed("loop: boom")
    local stored = list.mapped(app.agent.session:entries(), function(entry)
        return entry.message
    end)
    assert.same({ "error: uji stopped before this tool returned a result" }, agent.tool_results(stored))
    assert.equal("loop: boom", agent.last_error(stored))
end)

it("sends the queued message once the turn is interrupted", { timeout = 20 }, function()
    local mock = agent.serve(function(round)
        if round == 0 then
            return server.tool_calls(0, { { "run_command", '{"command":"sleep 30"}' } })
        end
        return server.text("done")
    end)
    agent.allow_all()
    uji.on("tool_started", function()
        uji.session.submit("instead")
        uji.defer(0.5, uji.session.interrupt)
    end)
    local messages = run(mock.url)
    local types = {}
    for index, message in ipairs(messages) do
        types[index] = message.type == "user" and message.text or message.type
    end
    assert.same({ "go", "assistant", "tool", "error", "instead", "assistant" }, types)
    local turns = mock:turns()
    assert.equal(2, #turns)
    local sent = turns[2].body.messages
    assert.equal("instead", sent[#sent].content)
    assert.equal("done", agent.last_answer(messages))
end)

it("drops the connection when a stream is interrupted", { timeout = 20 }, function()
    local mock = agent.serve(function()
        return server.drip('data: {"choices":[{"index":0,"delta":{"content":"."}}]}', 0.2)
    end)
    uji.defer(1, uji.session.interrupt)
    local messages = run(mock.url)
    assert.equal("interrupted", agent.last_error(messages))
    local waited = uji.os.clock()
    while mock.dropped == 0 and uji.os.clock() - waited < 3 do
        uji.sleep(0.05)
    end
    assert.equal(1, mock.dropped)
end)

it("gives up on and retries a stream that only sends keepalives", { timeout = 6 }, function()
    local mock = agent.serve(function()
        return server.drip('data: {"choices":[{"index":0,"delta":{}}]}', 0.2)
    end)
    uji.api.stream.idle = 1
    sandbox.file("notes.txt", "alpha\nline two\ngamma\n")
    agent.provider(mock.url, 100000)
    uji.model.use({ provider = "test", model = "m" })
    uji.session.submit("go")
    local waited = uji.os.clock()
    while #mock:turns() < 2 and uji.os.clock() - waited < 5 do
        uji.sleep(0.05)
    end
    assert.is_true(#mock:turns() >= 2)
end)

it("sends a message that waits for compaction once it is done", { timeout = 20 }, function()
    local mock = agent.serve(function()
        return server.text("done")
    end)
    local history = {}
    for turn = 0, 5 do
        history[#history + 1] = { type = "user", text = "question " .. turn }
        history[#history + 1] = { type = "assistant", text = string.rep("answer ", 400) }
    end
    local messages = agent.run({ url = mock.url, context = 4000, history = history })
    assert.is_true(compacted(mock))
    local turns = mock:turns()
    assert.equal(1, #turns)
    local sent = turns[1].body.messages
    assert.equal("go", sent[#sent].content)
    assert.equal("done", agent.last_answer(messages))
end)

it("says why a compaction failed and gives it the model's output budget", { timeout = 20 }, function()
    local compacting = {}
    local mock = server.start(function(request)
        if server.summarising(request) then
            compacting[#compacting + 1] = request.body
            return server.status(500, "the summariser broke")
        end
        return server.text("done")
    end)
    local history = {}
    for turn = 0, 5 do
        history[#history + 1] = { type = "user", text = "question " .. turn }
        history[#history + 1] = { type = "assistant", text = string.rep("answer ", 400) }
    end
    local notices = {}
    uji.on("notice", function(notice)
        notices[#notices + 1] = notice.text
    end)
    agent.run({ url = mock.url, context = 4000, history = history })
    assert.is_true(#compacting >= 1)
    local joined = table.concat(notices, "\n")
    assert.is_true(joined:find("could not compact", 1, true) ~= nil, joined)
    assert.is_true(joined:find("the summariser broke", 1, true) ~= nil, joined)
end)

it("compacts a conversation that no longer leaves room for its reply", { timeout = 20 }, function()
    local mock = agent.serve(function()
        return server.text("done")
    end)
    agent.provider(mock.url, 3000)
    uji.model.use({ provider = "test", model = "m" })
    local gate = 3000 - 1000
    while app.session:used_tokens() < gate + 50 do
        app.session:append({ type = "user", text = "question" })
        app.session:append({ type = "assistant", text = string.rep("answer ", 40) })
    end
    assert.is_true(app.session:used_tokens() < 3000 - math.floor(3000 / 4), "the history should fit the reply it asks for")
    uji.session.submit("go")
    wait.eventually(function()
        return not app.agent:working()
    end)
    assert.is_true(compacted(mock))
end)

it("asks for no more reply than the window has left", { timeout = 20 }, function()
    local mock = agent.serve(function()
        return server.text("done")
    end)
    uji.provider.add({
        id = "test",
        name = "Test",
        api = uji.api.responses(),
        base_url = mock.url .. "/v1",
        models = { { id = "m", context = 1100, output = 1000 } },
    })
    uji.model.use({ provider = "test", model = "m" })
    app.session:append({ type = "user", text = string.rep("filler ", 200) })
    require("uji.core.task").spawn_in({ session = app.session }, function()
        require("uji.core.model").generate({ messages = { { type = "user", text = "hi" } } })
    end)
    wait.eventually(function()
        return #mock.requests > 0
    end)
    assert.is_true(mock.requests[1].body.max_output_tokens < 1000)
end)

it("leaves headroom under the window for the token estimate", { timeout = 20 }, function()
    local mock = agent.serve(function()
        return server.text("done")
    end)
    uji.provider.add({
        id = "test",
        name = "Test",
        api = uji.api.responses(),
        base_url = mock.url .. "/v1",
        models = { { id = "m", context = 20000, output = 15000 } },
    })
    uji.model.use({ provider = "test", model = "m" })
    app.session:append({ type = "user", text = string.rep("a", 20000) })
    require("uji.core.task").spawn_in({ session = app.session }, function()
        require("uji.core.model").stream({
            system = "",
            messages = { { type = "user", text = "hi" } },
            tools = {},
            effort = "off",
            max_output = 15000,
            cache = "off",
        })
    end)
    wait.eventually(function()
        return #mock.requests > 0
    end)
    local tokens = require("uji.core.agent.tokens")
    local used = tokens.estimate(string.rep("a", 20000))
    assert.equal(20000 - used - math.floor(used / 6), mock.requests[1].body.max_output_tokens)
end)

it("asks the summariser for no more than its window has left", { timeout = 20 }, function()
    local mock = agent.serve(function()
        return server.text("done")
    end)
    uji.provider.add({
        id = "test",
        name = "Test",
        api = uji.api.responses(),
        base_url = mock.url .. "/v1",
        models = { { id = "m", context = 20000, output = 15000 } },
    })
    uji.model.use({ provider = "test", model = "m" })
    require("uji.core.task").spawn_in({ session = app.session }, function()
        require("uji.core.model").generate({
            system = "",
            messages = { { type = "user", text = string.rep("a", 60000) } },
            standalone = true,
        })
    end)
    wait.eventually(function()
        return #mock.requests > 0
    end)
    local tokens = require("uji.core.agent.tokens")
    local used = tokens.estimate(string.rep("a", 60000))
    assert.equal(math.max(math.max(20000 - used - math.floor(used / 6), 1), 16), mock.requests[1].body.max_output_tokens)
end)

it("tells how much of the window the conversation may use", function()
    local mock = agent.serve(function()
        return server.text("done")
    end)
    agent.provider(mock.url, 10000)
    uji.model.use({ provider = "test", model = "m" })
    assert.equal(10000, uji.session.context().window)
    assert.equal(5000, uji.session.context().usable)
end)

it("knows the errors that mean the context is too long", function()
    local model = require("uji.core.model")
    local deepseek =
        '{"error":{"message":"This model\'s maximum context length is 1048576 tokens. However, you requested 1049646 tokens (659345 in the messages, 390301 in the completion).","type":"invalid_request_error"}}'
    assert.is_true(model.overflow({ kind = "http", status = 400, message = deepseek }))
    assert.is_true(model.overflow({ kind = "http", status = 400, message = "prompt is too long: 210000 tokens > 200000 maximum" }))
    assert.is_true(model.overflow({ kind = "http", status = 413, message = "input token count exceeds the maximum" }))
    assert.is_false(model.overflow({ kind = "http", status = 400, message = "invalid model" }))
    assert.is_false(model.overflow({ kind = "http", status = 500, message = "context length" }))
end)

it("prunes oversized tool results, keeping their head and tail", function()
    local prune = require("uji.core.agent.prune")
    assert.is_nil(prune.content(string.rep("a", 8192)))
    local trimmed = prune.content(string.rep("h", 4096) .. string.rep("m", 30000) .. string.rep("t", 1024))
    assert.is_not_nil(trimmed)
    assert.equal(string.rep("h", 4096) .. prune.MARKER .. string.rep("t", 1024), trimmed)
    local fancy = prune.content("😀" .. string.rep("a", 9000))
    assert.is_not_nil(fancy)
    assert.equal(fancy, sys.lossy(fancy), "pruning never cuts a character in half")
    assert.equal("😀", fancy:sub(1, 4))
end)

it("prunes and retries when the provider says the context is too long", { timeout = 20 }, function()
    local body =
        '{"error":{"message":"This model\'s maximum context length is 100000 tokens. However, you requested 120000 tokens (112000 in the messages, 8000 in the completion)."}}'
    local turns = 0
    local mock = server.start(function(request)
        if not server.has_tools(request) then
            return server.text("Title")
        end
        turns = turns + 1
        if turns == 1 then
            return server.status(400, body)
        end
        return server.text("done")
    end)
    agent.provider(mock.url, 100000)
    uji.model.use({ provider = "test", model = "m" })
    uji.context.configure({ compaction = { enabled = false } })
    app.session:rename("test")
    app.session:append({ type = "user", text = "start" })
    app.session:append({ type = "assistant", text = "", tool_calls = { { id = "c1", name = "run_command", arguments = "{}" } } })
    app.session:append({ type = "tool", tool_call_id = "c1", name = "run_command", content = string.rep("x", 40000) })
    local finished = sys.promise()
    uji.on("turn_finished", function()
        finished:resolve()
    end)
    uji.session.submit("go")
    finished:await()
    local turns_sent = mock:turns()
    assert.equal(2, #turns_sent)
    local first_tool
    for _, message in ipairs(turns_sent[1].body.messages) do
        if message.role == "tool" then
            first_tool = message.content
        end
    end
    assert.is_true(#first_tool > 30000)
    local messages = agent.messages()
    assert.equal("done", agent.last_answer(messages))
    assert.is_nil(agent.last_error(messages))
    local tool
    for _, message in ipairs(messages) do
        if message.type == "tool" then
            tool = message.content
        end
    end
    assert.truthy(tool:find("[... tool result middle pruned ...]", 1, true))
    assert.is_true(#tool < 6000)
end)

it("makes a summary request smaller when the model says it is too long", { timeout = 20 }, function()
    local compacting = {}
    local mock = server.start(function(request)
        if server.summarising(request) then
            compacting[#compacting + 1] = request
            if #compacting == 1 then
                return server.status(400, '{"error":{"message":"This model\'s maximum context length exceeded"}}')
            end
            return server.text("SUMMARY OF EARLIER WORK")
        end
        return server.text("done")
    end)
    seeded()
    agent.provider(mock.url, 4000)
    uji.model.use({ provider = "test", model = "m" })
    assert.is_true(app.agent:fold(app.agent:keep_recent()))
    assert.is_true(#compacting >= 2, "requests sent: " .. #compacting)
    assert.is_true(#compacting[1].raw > #compacting[2].raw, "the second summary request is smaller")
    local stored = app.session:entries()
    assert.equal("compaction", stored[#stored].message.type)
    assert.truthy(stored[#stored].message.summary:find("SUMMARY OF EARLIER WORK", 1, true))
end)

it("stops asking for summaries after three failures and starts over after one works", { timeout = 20 }, function()
    local compacting = 0
    local failing = true
    local mock = server.start(function(request)
        if server.summarising(request) then
            compacting = compacting + 1
            if failing then
                return server.status(400, '{"error":{"message":"bad request"}}')
            end
            return server.text("SUMMARY OF EARLIER WORK")
        end
        return server.text("done")
    end)
    seeded()
    agent.provider(mock.url, 1000)
    uji.model.use({ provider = "test", model = "m" })
    assert.is_false(app.agent:fold(app.agent:keep_recent()))
    assert.is_false(app.agent:fold(app.agent:keep_recent()))
    assert.is_false(app.agent:fold(app.agent:keep_recent()))
    assert.equal(3, app.agent.compaction_failures)
    assert.is_true(app.agent:compaction_blocked())
    local before = compacting
    assert.is_false(app.agent:compact_if_needed())
    assert.equal(before, compacting, "a blocked compaction asks the model nothing")
    failing = false
    assert.is_true(app.agent:fold(app.agent:keep_recent()))
    assert.equal(0, app.agent.compaction_failures)
    assert.is_false(app.agent:compaction_blocked())
end)

it("reports the context the provider counted", { timeout = 10 }, function()
    local mock = agent.serve(function()
        return server.text("done")
    end)
    agent.run({ url = mock.url })
    assert.equal(12, uji.session.context().used)
end)

it("shows the compaction while the summary is written, and stops it on esc", { timeout = 20 }, function()
    summarising()
    seeded()
    uji.session.submit("go")
    wait.eventually(function()
        return app.agent:compacting()
    end)
    assert.is_true(app.agent.compaction.messages > 0, "the compaction says how many messages it folds")
    assert.truthy(table.concat(screen.rows(true)):find("Compacting the conversation", 1, true))
    assert.is_true(app.agent:interrupt())
    assert.is_nil(app.agent.compaction)
    wait.eventually(function()
        return not app.agent:working()
    end)
    for _, message in ipairs(app.session:messages()) do
        assert.is_not_equal("compaction", message.type)
    end
end)

it("moves the spinner while the summary is written", { timeout = 20 }, function()
    summarising(2)
    seeded()
    uji.session.submit("go")
    wait.eventually(function()
        return app.agent:compacting()
    end)
    local function line()
        for _, row in ipairs(screen.rows(true)) do
            if row:find("Compacting the conversation", 1, true) then
                return row
            end
        end
    end
    local first = assert(line(), "the compaction line is not on screen")
    sys.sleep(0.25)
    assert.is_not_equal(first, line(), "the compaction line never moved")
end)

it("folds the session and keeps what it wrote", { timeout = 20 }, function()
    summarising()
    seeded()
    uji.task.spawn(function()
        app.agent:fold(app.agent:keep_recent())
    end)
    wait.eventually(function()
        return app.agent:compacting()
    end)
    assert.is_true(app.agent.compaction.messages > 0, "a fold says how many messages it folds")
    wait.eventually(function()
        return not app.agent:compacting()
    end)
    local stored = app.session:entries()
    assert.equal("compaction", stored[#stored].message.type, "a fold writes the summary to the session")
end)

it("does not remember a stopped manual compaction", { timeout = 20 }, function()
    summarising()
    seeded()
    assert.is_true(app.agent:compact())
    wait.eventually(function()
        return app.agent:compacting()
    end)
    assert.is_true(app.agent:interrupt())
    assert.is_nil(app.agent.compaction)
    assert.is_falsy(app.agent.skip_compaction)
end)

it("brings the compacted marker into view", { size = { 80, 12 }, timeout = 20 }, function()
    summarising()
    seeded()
    app.agent:compact()
    ui.scroll:scroll(-20)
    wait.eventually(function()
        return not app.agent:working()
    end)
    local rule = ui.theme.tokens.symbols.rule
    local found
    for _, row in ipairs(screen.rows()) do
        if row:find("compacted", 1, true) and row:find(rule, 1, true) then
            found = row
            break
        end
    end
    assert.truthy(found, "the marker is on screen")
end)

describe("a plugin", function()
    local function echo()
        return agent.serve(function(round)
            if round == 0 then
                return server.tool_calls(0, { { "run_command", '{"command":"echo hi"}' } })
            end
            return server.text("done")
        end)
    end

    local function answering(allow)
        uji.ui.confirm = function(request)
            return request.body:find("echo hi", 1, true) ~= nil and allow
        end
    end

    it("allows a call by answering the approval question", { timeout = 10 }, function()
        answering(true)
        local results = agent.tool_results(run(echo().url))
        assert.truthy(results[1]:find("hi", 1, true))
    end)

    it("denies a call by answering the approval question", { timeout = 10 }, function()
        answering(false)
        assert.same({ "denied: user denied" }, agent.tool_results(run(echo().url)))
    end)
end)
