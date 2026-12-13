local field = require("uji.builtin.tools.field")
local jobs = require("uji.core.jobs")
local ui = require("uji.core.ui")

local OUTPUT = {
    type = "object",
    properties = {
        id = { type = "integer", description = "The job id run_command gave.", minimum = 1 },
        wait = {
            type = "boolean",
            description = "Wait for the job to end, then return what it printed. Streams its output while it runs.",
        },
    },
    required = { "id" },
    additionalProperties = false,
}

local PARAMETERS = {
    type = "object",
    properties = {
        id = { type = "integer", description = "The job id run_command gave.", minimum = 1 },
    },
    required = { "id" },
    additionalProperties = false,
}

local function subject(args)
    local id = field.count(args, "id")
    return id and string.format(ui.theme.tokens.text.job, id)
end

local function lookup(args)
    local id = field.count(args, "id")
    local job = id and jobs.get(id)
    if not job then
        return nil, "error: there is no job " .. tostring(args.id) .. "; use an id run_command gave"
    end
    return job
end

uji.tool.add("job_output", {
    description = "Read what a background job printed since the last time you read it, with its status and exit "
        .. "code. Pass `wait` to wait for a running job to end, which returns as soon as it does and streams "
        .. "its output while it runs. uji sends you a job's output when the job ends, so do not sleep or loop "
        .. "waiting.",
    parameters = OUTPUT,
    subject = subject,
    policy = "allow",
    display = { label = "Output", question = "Read the output of a background job?" },
    run = function(args, ctx)
        local job, err = lookup(args)
        if not job then
            return err
        end
        if args.wait == true then
            jobs.wait(job, ctx.progress)
        end
        return jobs.output(job)
    end,
})

uji.tool.add("stop_job", {
    description = "Stop a background job that is still running.",
    parameters = PARAMETERS,
    subject = subject,
    policy = "allow",
    execution = "sequential",
    display = { label = "Stop", question = "Stop a background job?" },
    run = function(args)
        local job, err = lookup(args)
        if not job then
            return err
        end
        if jobs.stop(job) then
            return "stopped job " .. job.id
        end
        return "error: job " .. job.id .. " is not running"
    end,
})
