local field = require("uji.builtin.tools.field")

local function occurrences(text, old)
    local count, at = 0, 1
    while true do
        local first, last = text:find(old, at, true)
        if not first then
            return count
        end
        count, at = count + 1, last + 1
    end
end

local function replace(text, old, new, all)
    local parts, at = {}, 1
    repeat
        local first, last = text:find(old, at, true)
        if not first then
            break
        end
        parts[#parts + 1] = text:sub(at, first - 1)
        parts[#parts + 1] = new
        at = last + 1
    until not all
    parts[#parts + 1] = text:sub(at)
    return table.concat(parts)
end

local function line_of(text, at)
    local count, index = 1, 1
    while true do
        local found = text:find("\n", index, true)
        if not found or found >= at then
            return count
        end
        count = count + 1
        index = found + 1
    end
end

local function apply(args)
    local missing = field.missing(args, "path", "old_string")
    if missing then
        return nil, missing
    end
    local path = field.text(args, "path")
    local old = field.text(args, "old_string")
    local new = field.text(args, "new_string")
    local all = args.replace_all == true
    if old == new then
        return nil, "error: old_string and new_string are identical"
    end
    local text, err = uji.fs.read(path)
    if not text then
        return nil, "error: " .. err
    end
    local first = text:find(old, 1, true)
    if not first then
        return nil,
            "error: old_string was not found in "
                .. path
                .. ". Read the file again and copy the "
                .. "snippet exactly, without line-number prefixes."
    end
    local count = occurrences(text, old)
    if count > 1 and not all then
        return nil,
            string.format("error: old_string matches %d places in %s. ", count, path)
                .. "Add surrounding lines to make it unique, or pass replace_all: true."
    end
    return { path = path, before = text, after = replace(text, old, new, all), all = all, count = count, line = line_of(text, first) }
end

uji.tool.add("edit_file", {
    description = "Replace an exact snippet of an existing file, leaving the rest untouched. This is the tool "
        .. "to use for changing code. `old_string` must reproduce the file's current text byte for "
        .. "byte, including indentation and newlines, and must appear exactly once unless "
        .. "`replace_all` is true - include a few surrounding lines to make it unique. Do not include "
        .. "the `NNN| ` line-number prefixes that read_file adds. To delete code, pass an empty "
        .. "`new_string`.",
    guidance = "Use `edit_file` for every change to an existing file. Copy `old_string` byte for byte from the "
        .. "file's current text, including indentation and newlines; include a few surrounding lines when the "
        .. "snippet would otherwise match more than once. Keep each edit to one focused change. If it says the "
        .. "snippet was not found, read the region again and copy it exactly instead of guessing. An empty "
        .. "`new_string` deletes the snippet; `replace_all` replaces every match.",
    parameters = {
        type = "object",
        properties = {
            path = {
                type = "string",
                description = "Path to the file to edit: absolute, relative to the working directory, or starting "
                    .. "with `~/`. A `*` stands for any part of a name when exactly one file matches.",
            },
            old_string = {
                type = "string",
                description = "Exact text to find, copied verbatim from the file.",
            },
            new_string = {
                type = "string",
                description = "Text to put in its place. Empty string deletes the snippet.",
            },
            replace_all = {
                type = "boolean",
                description = "Replace every occurrence instead of requiring exactly one. Defaults to false.",
            },
        },
        required = { "path", "old_string", "new_string" },
        additionalProperties = false,
    },
    resolve = field.resolve,
    subject = field.subject("path"),
    path = true,
    policy = "ask",
    execution = "sequential",
    display = {
        label = "Update",
        question = "Would you like to make the following edit?",
        preview = function(args)
            local edit = apply(args)
            return edit and uji.diff(edit.before, edit.after, edit.path)
        end,
    },
    run = function(args)
        local edit, err = apply(args)
        if not edit then
            return err
        end
        local written, failure = uji.fs.write(edit.path, edit.after)
        if not written then
            return "error: " .. failure
        end
        local text = edit.all and string.format("edited %s: replaced %d occurrences", edit.path, edit.count)
            or string.format("edited %s at line %d", edit.path, edit.line)
        return { text = text, diff = uji.diff(edit.before, edit.after, edit.path) }
    end,
})
