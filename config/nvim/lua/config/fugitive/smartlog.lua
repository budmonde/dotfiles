local M = {}
local attach_callback

local function reopen(result)
    local args = { "++curwin", "-p" }
    for _, arg in ipairs(vim.list_extend(vim.deepcopy(result.flags or {}), result.args)) do
        table.insert(args, vim.fn.shellescape(arg))
    end
    vim.cmd.Git({ args = { table.concat(args, " ") } })
end

local aliases = {
    sl = true,
    sl1 = true,
    sl2 = true,
    sl3 = true,
    ssl = true,
    ssl1 = true,
    ssl2 = true,
    ssl3 = true,
    ["sl1-specific"] = true,
    ["sl2-specific"] = true,
    ["sl3-specific"] = true,
}

local highlights = {
    FugitiveSmartlogAbsoluteDate = "Aqua",
    FugitiveSmartlogArrow = "Yellow",
    FugitiveSmartlogAuthor = "Grey",
    FugitiveSmartlogCommittedDate = "Aqua",
    FugitiveSmartlogCommitter = "Grey",
    FugitiveSmartlogDecoration = "Yellow",
    FugitiveSmartlogGraph = "Grey",
    FugitiveSmartlogHash = "Blue",
    FugitiveSmartlogHead = "Aqua",
    FugitiveSmartlogLocal = "Green",
    FugitiveSmartlogRelativeDate = "Green",
    FugitiveSmartlogRemote = "Red",
    FugitiveSmartlogTag = "Yellow",
}

local function session_result(result)
    return { git_dir = result.git_dir, flags = result.flags or {}, args = result.args }
end

function M.capture(buffer)
    local result = vim.b[buffer].smartlog_session
    if result then
        return result
    end
    -- Also handle smartlogs opened before the session module was loaded.
    local title = vim.b[buffer].tab_title
    if title and title.kind == "git" and title.title == "smartlog" then
        result = vim.fn.FugitiveResult(buffer)
        if type(result) == "table" and result.args then
            return session_result(result)
        end
    end
end

local function configure_buffer(result, on_attach)
    result = result or vim.fn.FugitiveResult(vim.api.nvim_get_current_buf())
    local alias = type(result) == "table" and result.args and result.args[1]
    if not aliases[alias] then
        return
    end

    vim.b.tab_title = require("config.fugitive.titles").for_repository(result.git_dir, "smartlog")
    vim.b.smartlog_session = session_result(result)

    if on_attach then
        on_attach(vim.api.nvim_get_current_buf(), {
            refresh = function()
                reopen(result)
                configure_buffer(result, on_attach)
            end,
        })
    end

    vim.cmd([[
        syntax match FugitiveSmartlogGraph /^[*|\/\\ ]\+/
        syntax match FugitiveSmartlogHash /\<\x\{4,40\}\ze - /
        syntax region FugitiveSmartlogDecoration start=/\s(\ze[^()]*)\s*$/ end=/)$/ contains=FugitiveSmartlogLocal,FugitiveSmartlogRemote,FugitiveSmartlogTag,FugitiveSmartlogHead,FugitiveSmartlogArrow
        syntax match FugitiveSmartlogLocal /[[:alnum:]_.-]\+/ contained
        syntax match FugitiveSmartlogRemote /\<[[:alnum:]_.-]\+\/[[:alnum:]_.\/-]\+\>/ contained
        syntax match FugitiveSmartlogTag /tag: [^,)]*/ contained
        syntax keyword FugitiveSmartlogHead HEAD contained
        syntax match FugitiveSmartlogArrow /->/ contained
        syntax match FugitiveSmartlogRelativeDate /([^)]\+ ago)/ containedin=ALL
        syntax match FugitiveSmartlogCommittedDate /(committed: [^)]\+)/ containedin=ALL
        syntax match FugitiveSmartlogAuthor /- \zs\%(\%( - \)\@!.\)\{-}\ze\%(\s\+([^()]*)\)\?$/
        syntax match FugitiveSmartlogCommitter /(committer: [^)]\+)/ containedin=ALL
        syntax match FugitiveSmartlogAbsoluteDate /[A-Z][a-z]\{2}, \d\{1,2} [A-Z][a-z]\{2} \d\{4} \d\{2}:\d\{2}:\d\{2} [+-]\d\{4}/ containedin=ALL
    ]])

    for group, link in pairs(highlights) do
        vim.api.nvim_set_hl(0, group, { default = true, link = link })
    end
end

function M.setup(group, options)
    options = options or {}
    attach_callback = options.on_attach
    vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "FugitivePager",
        callback = function()
            configure_buffer(nil, options.on_attach)
        end,
    })
end

function M.restore(window, result)
    -- Supply a Git repository without changing the window's directory or
    -- assigning Git state to an editing buffer.
    local buffer = vim.api.nvim_create_buf(false, true)
    vim.bo[buffer].bufhidden = "wipe"
    vim.b[buffer].git_dir = result.git_dir
    vim.api.nvim_win_set_buf(window, buffer)
    reopen(result)
    configure_buffer(result, attach_callback)
end

return M
