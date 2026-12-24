local Suggestions = require("uji.core.suggestions")

local INLINE =
    "Reviewed the feature. The old `Suggestions.split` matched the *first* `<suggestions>` anywhere in the reply and dropped everything after `</suggestions>`. That was a bug."
local FENCED = "The format:\n\n```\n<suggestions>\n- sample\n</suggestions>\n```\n\nDone."
local REAL = "The answer.\n\n<suggestions>\n- Next step\n</suggestions>\n\nThat is all."
local BOTH = "A tag like <suggestions> is not a block.\n\nThe answer.\n\n<suggestions>\n- Next\n</suggestions>"

describe("a suggestion block", function()
    it("is never read from an inline mention", function()
        local text, items = Suggestions.split(INLINE)
        assert.equal(INLINE, text)
        assert.is_nil(items)
    end)

    it("is never read from a fenced example", function()
        for _, text in ipairs({
            FENCED,
            "The format:\n\n~~~\n<suggestions>\n- sample\n</suggestions>\n~~~\n\nDone.",
            "The format:\n\n````\n<suggestions>\n- sample\n</suggestions>\n````\n\nDone.",
            "The format:\n\n    <suggestions>\n    - sample\n    </suggestions>\n\nDone.",
        }) do
            local kept, items = Suggestions.split(text)
            assert.equal(text, kept)
            assert.is_nil(items)
        end
    end)

    it("is split off and the text after it is kept", function()
        local text, items = Suggestions.split(REAL)
        assert.equal("The answer.\n\nThat is all.", text)
        assert.same({ "Next step" }, items)
    end)

    it("is read after an inline mention, and the mention stays", function()
        local text, items = Suggestions.split(BOTH)
        assert.equal("A tag like <suggestions> is not a block.\n\nThe answer.", text)
        assert.same({ "Next" }, items)
    end)

    it("is read when it is not closed", function()
        local text, items = Suggestions.split("The answer.\n\n<suggestions>\n- One\n- Two")
        assert.equal("The answer.", text)
        assert.same({ "One", "Two" }, items)
    end)

    it("is read when indented or written with CRLF lines", function()
        local clean, items = Suggestions.split("The answer.\n\n  <suggestions>\n  - One\n  </suggestions>")
        assert.equal("The answer.", clean)
        assert.same({ "One" }, items)
        local crlf_clean, crlf_items = Suggestions.split("The answer.\r\n\r\n<suggestions>\r\n- One\r\n- Two\r\n</suggestions>\r\n")
        assert.equal("The answer.", crlf_clean)
        assert.same({ "One", "Two" }, crlf_items)
    end)

    it("is read from the very start and keeps what follows", function()
        local clean, items = Suggestions.split("<suggestions>\n- One\n</suggestions>\n\nThat is all.")
        assert.equal("That is all.", clean)
        assert.same({ "One" }, items)
    end)
end)
