local executor = require("uji.core.executor")
local sys = require("uji.sys")

it("runs the calls together and keeps the results in call order", function()
    local log = {}
    local results = executor
        .Parallel({
            {
                run = function()
                    log[#log + 1] = "slow"
                    sys.sleep(0.05)
                    log[#log + 1] = "slow done"
                    return "slow"
                end,
            },
            {
                run = function()
                    log[#log + 1] = "fast"
                    return "fast"
                end,
            },
        })
        :execute()
    assert.same({ "slow", "fast", "slow done" }, log)
    assert.equal("slow", results[1].value)
    assert.equal("fast", results[2].value)
end)

it("cancels the calls that are still running and leaves the finished ones", function()
    local started = sys.promise()
    local batch = executor.Parallel({
        {
            run = function()
                return "kept"
            end,
        },
        {
            run = function()
                started:resolve()
                sys.sleep(1)
                return "never"
            end,
        },
        {
            run = function()
                return "never"
            end,
        },
    }, { limit = 2 })
    sys.task.spawn(function()
        started:await()
        batch:cancel("interrupted")
    end)
    local results = batch:execute()
    assert.equal("completed", results[1].status)
    assert.equal("kept", results[1].value)
    assert.equal("cancelled", results[2].status)
    assert.equal("interrupted", results[2].reason)
    assert.equal("cancelled", results[3].status)
end)
