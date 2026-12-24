local agent = require("support.agent")
local app = require("uji.core.app")
local screen = require("support.ui")
local server = require("support.server")
local Suggestions = require("uji.core.suggestions")
local sys = require("uji.sys")
local ui = require("uji.core.ui")
local wait = require("support.wait")

local NEXT = "Add a test for it"
local REPLY = "the answer\n\n<suggestions>\n" .. NEXT .. "\nExplain the change\n</suggestions>"

local function serve(opts)
    opts = opts or {}
    local mock = agent.serve(function()
        return server.text(opts.reply or REPLY)
    end)
    agent.allow_all()
    agent.run({ url = mock.url, prompt = "fix the bug" })
    return mock
end

local function shown(text)
    return screen.screen():find(text, 1, true) ~= nil
end

describe("the next turn suggestion", function()
    it("shows the first suggestion in the empty input line and keeps it out of the reply", function()
        serve()
        wait.eventually(function()
            return shown(NEXT)
        end)
        assert.equal("", ui.composer:text(), "the suggestion stays out of the draft")
        local messages = agent.messages()
        assert.equal("the answer", messages[#messages].text)
        assert.is_false(shown("<suggestions>"))
    end)

    it("puts the suggestion on the input line when Tab is pressed", function()
        serve()
        wait.eventually(function()
            return ui:ghost() ~= nil
        end)
        screen.press("tab")
        assert.equal(NEXT, ui.composer:text())
        assert.is_nil(ui:ghost(), "the ghost is gone once it is taken")
    end)

    it("draws the ghost in the suggestion style", function()
        serve()
        wait.eventually(function()
            return ui:ghost() ~= nil
        end)
        local found
        for _, run in ipairs(screen.runs()) do
            if run.text == NEXT then
                found = run
            end
        end
        assert.is_not_nil(found, "the ghost is drawn")
        assert.is_not_nil(found.fg, "the ghost has a colour of its own")
        assert.is_nil(table.concat(found.modifiers or {}, ","):find("dim", 1, true), "the ghost is not dimmed")
    end)

    it("drops the suggestion as soon as you type", function()
        serve()
        wait.eventually(function()
            return ui:ghost() ~= nil
        end)
        screen.typing("n")
        assert.equal("n", ui.composer:text())
        assert.is_nil(ui:ghost())
        assert.is_false(shown(NEXT))
    end)

    it("drops the suggestion when Esc is pressed", function()
        serve()
        wait.eventually(function()
            return ui:ghost() ~= nil
        end)
        screen.press("esc")
        assert.is_nil(ui:ghost())
        assert.equal("", ui.composer:text())
    end)

    it("asks for suggestions in the prompt of the turn itself", function()
        local mock = serve()
        wait.eventually(function()
            return ui:ghost() ~= nil
        end)
        assert.truthy(server.system(mock:turns()[1]):find(Suggestions.OPEN, 1, true))
    end)

    it("leaves the prompt and the input alone when the setting is off", function()
        uji.ui.configure({ suggest = { next = false } })
        local mock = serve()
        sys.sleep(0.2)
        assert.is_nil(ui:ghost())
        for _, request in ipairs(mock.requests) do
            assert.is_nil(server.system(request):find(Suggestions.OPEN, 1, true))
        end
    end)

    it("keeps the block out of the streamed transcript", function()
        ui.stream:clear()
        ui:delta({ kind = "text", text = "the answer\n\n<suggestions>\n- Hidden next\n</suggestions>\n\nThat is all." })
        ui.stream:reveal_all()
        local rows = table.concat(screen.rows(true))
        assert.truthy(rows:find("the answer", 1, true))
        assert.truthy(rows:find("That is all.", 1, true))
        assert.is_nil(rows:find("<suggestions>", 1, true))
        assert.is_nil(rows:find("Hidden next", 1, true))
    end)

    it("splits the block off the reply and cleans its lines", function()
        local text, items =
            Suggestions.split('the answer\n\n<suggestions>\n1. Run the tests\n- "Explain it"\n* Check the diff\n</suggestions>')
        assert.equal("the answer", text)
        assert.same({ "Run the tests", "Explain it", "Check the diff" }, items)
    end)

    it("takes the last block and keeps the text around it", function()
        local reply =
            "for example:\n\n<suggestions>\n- old\n</suggestions>\n\nNow the real one:\n\n<suggestions>\n- new\n</suggestions>\n\nThat is everything."
        local text, items = Suggestions.split(reply)
        assert.same({ "new" }, items)
        assert.equal("for example:\n\n<suggestions>\n- old\n</suggestions>\n\nNow the real one:\n\nThat is everything.", text)
    end)

    it("leaves a mention and a fenced example in the reply", function()
        local inline = "The tag <suggestions> is just a marker.\n\nThe answer."
        local text, items = Suggestions.split(inline)
        assert.equal(inline, text)
        assert.is_nil(items)
        local fenced = "Here is the format:\n\n```\n<suggestions>\n- example one\n</suggestions>\n```\n\nThat is all."
        local kept, none = Suggestions.split(fenced)
        assert.equal(fenced, kept)
        assert.is_nil(none)
    end)

    it("keeps a mention and the text after the block in the reply", function()
        local mock = agent.serve(function()
            return server.text(
                "The tag <suggestions> is just a marker.\n\nThe answer.\n\n<suggestions>\n- Next step\n</suggestions>\n\nThat is all."
            )
        end)
        agent.allow_all()
        agent.run({ url = mock.url, prompt = "explain" })
        wait.eventually(function()
            return ui:ghost() ~= nil
        end)
        assert.equal("Next step", ui:ghost())
        assert.equal("The tag <suggestions> is just a marker.\n\nThe answer.\n\nThat is all.", agent.messages()[#agent.messages()].text)
    end)

    it("leaves a fenced example of the block alone while streaming", function()
        local reply = "Here is the format:\n\n```\n<suggestions>\n- example one\n</suggestions>\n```\n\nThat is all."
        local seen = ""
        uji.on("stream_delta", function(payload)
            if payload.kind == "text" then
                seen = seen .. payload.text
            end
        end)
        local mock = agent.serve(function()
            return server.text(reply)
        end)
        agent.allow_all()
        agent.run({ url = mock.url, prompt = "show the format" })
        sys.sleep(0.2)
        assert.is_nil(ui:ghost())
        assert.equal(reply, agent.messages()[#agent.messages()].text)
        assert.equal(reply, seen)
    end)

    it("strips the block from a tool step without offering it", function()
        local message = {
            type = "assistant",
            text = "Let me check.\n\n<suggestions>\n- Mid step\n</suggestions>",
            tool_calls = { { id = "c1", name = "read_file", arguments = "{}" } },
        }
        app.agent:append(message)
        assert.equal("Let me check.", message.text)
        assert.is_nil(ui:ghost())
    end)

    it("hides the ghost once the setting is turned off", function()
        serve()
        wait.eventually(function()
            return ui:ghost() ~= nil
        end)
        uji.ui.configure({ suggest = { next = false } })
        assert.is_nil(ui:ghost())
    end)

    it("splits at most three suggestions out of the block", function()
        local _, items = Suggestions.split("<suggestions>\none\ntwo\nthree\nfour\n</suggestions>")
        assert.same({ "one", "two", "three" }, items)
    end)

    it("keeps a reply with no block as it is", function()
        local text, items = Suggestions.split("just an answer")
        assert.equal("just an answer", text)
        assert.is_nil(items)
    end)
end)
