uji.tool.add("ask_user", {
    description = "Ask the person a question and wait for their answer. Use it when a change or a setup needs "
        .. "something only they know, such as which backend, which url, or which of two files. Pass options when the "
        .. "answer is one of a few choices, best first, each with a label and a description of what it means, and leave "
        .. "them out when the person should type the answer.",
    guidance = "Ask only when you are blocked on a decision that is genuinely the user's: something you cannot "
        .. "settle from the request, the code, the config or a sensible default. Give the answers to choose "
        .. "between, the one you would pick first, each with a label and a line on what it means; leave the "
        .. "options out when the user should type the answer. The person can always write their own answer, so "
        .. "never pass a choice like `Other`. Do not ask what you could find out yourself, and do not ask whether "
        .. "to go ahead once the task is clear.",
    subject = function(args)
        return type(args) == "table" and type(args.question) == "string" and args.question or "a question"
    end,
    policy = "allow",
    execution = "sequential",
    parameters = {
        type = "object",
        properties = {
            question = { type = "string", description = "The question to put to the person, short and specific." },
            options = {
                type = "array",
                description = "The answers to choose between, the one you would pick first. They are shown as a list "
                    .. "the person picks from, with a row to write their own answer added for you, so never pass a "
                    .. 'choice like "Other". Leave it out when the person types the answer.',
                items = {
                    type = "object",
                    properties = {
                        label = { type = "string", description = "The choice, a few words." },
                        description = { type = "string", description = "What the choice means, so the person can tell them apart." },
                    },
                    required = { "label", "description" },
                    additionalProperties = false,
                },
            },
        },
        required = { "question" },
        additionalProperties = false,
    },
    run = function(args)
        local question = type(args) == "table" and args.question or nil
        if type(question) ~= "string" or question == "" then
            return "error: ask_user needs a question"
        end
        local answer = uji.ui.ask({
            title = question,
            choices = type(args.options) == "table" and args.options or nil,
        })
        if answer == nil then
            return "the person closed the question without answering"
        end
        return "the person answered: " .. answer
    end,
})
