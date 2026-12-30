local field = require("uji.builtin.tools.field")
local jobs = require("uji.core.jobs")
local ui = require("uji.core.ui")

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
        .. "code. uji sends you a job's output when the job ends, so do not sleep or loop waiting.",
    guidance = "Read what a background job printed since your last read, with its status and exit code. uji sends "
        .. "you a notice when a job ends, so do not sleep or poll for one: keep working on independent steps and "
        .. "read the output when you need it. Before your final answer, collect the output of still-relevant jobs.",
    parameters = PARAMETERS,
    subject = subject,
    policy = "allow",
    display = { label = "Output", question = "Read the output of a background job?" },
    run = function(args)
        local job, err = lookup(args)
        return job and jobs.output(job) or err
    end,
})

uji.tool.add("stop_job", {
    description = "Stop a background job that is still running.",
    guidance = "Stop a background job once it no longer matters, such as a dev server or watch build you started " .. "and no longer need.",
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
