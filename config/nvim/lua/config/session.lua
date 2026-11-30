local M = {}

function M.sidecar(file)
    -- Keep the existing filename so earlier saved views can still be loaded.
    return file .. ".smartlogs.json"
end

local function session_file(options)
    local config = require("persistence.config").options
    local directory = vim.fn.getcwd(-1, -1)
    local name = directory:gsub("[\\/:]+", "%%")
    if config.branch and (not options or options.branch ~= false)
        and vim.uv.fs_stat(vim.fs.joinpath(directory, ".git")) then
        local result = vim.system({ "git", "-C", directory, "branch", "--show-current" }, { text = true }):wait()
        local branch = result.code == 0 and vim.trim(result.stdout) or ""
        if branch ~= "" and branch ~= "main" and branch ~= "master" then
            name = name .. "%%" .. branch:gsub("[\\/:]+", "%%")
        end
    end
    return config.dir .. name .. ".vim"
end

function M.select(persistence, prompt, on_select)
    local directory = require("persistence.config").options.dir
    local seen = {}
    local items = {}
    for _, file in ipairs(persistence.list()) do
        local name = file:sub(#directory + 1, -5)
        local cwd = vim.split(name, "%%", { plain = true })[1]:gsub("%%", "/")
        if jit.os:find("Windows", 1, true) then
            cwd = cwd:gsub("^(%w)/", "%1:/")
        end
        if not seen[cwd] then
            seen[cwd] = true
            items[#items + 1] = { file = file, directory = cwd }
        end
    end
    vim.ui.select(items, {
        prompt = prompt,
        format_item = function(item) return vim.fn.fnamemodify(item.directory, ":p:~") end,
    }, function(item)
        if item then
            on_select(item)
        end
    end)
end

local function split_windows(tab)
    return vim.tbl_filter(function(window)
        local config = vim.api.nvim_win_get_config(window)
        return config.relative == "" and not config.external
    end, vim.api.nvim_tabpage_list_wins(tab))
end

local function capture()
    local views = {}
    local quickfix
    local smartlog = require("config.fugitive.smartlog")
    local tabs = vim.o.sessionoptions:find("tabpages", 1, true) and vim.api.nvim_list_tabpages()
        or { vim.api.nvim_get_current_tabpage() }
    for tabnr, tab in ipairs(tabs) do
        local windows = split_windows(tab)
        for index, window in ipairs(windows) do
            local buffer = vim.api.nvim_win_get_buf(window)
            local result = smartlog.capture(buffer)

            local entry
            if result then
                entry = { kind = "smartlog", result = result }
            elseif vim.bo[buffer].filetype == "NvimTree" then
                local tree = require("config.tree_session").capture(window)
                entry = tree and { kind = "tree", tree = tree }
            elseif vim.bo[buffer].buftype == "quickfix" and vim.fn.getwininfo(window)[1].loclist == 0 then
                quickfix = quickfix or require("config.fugitive.log_session").capture()
                entry = quickfix and { kind = "log" }
            end

            if entry then
                entry.tab = tabnr
                entry.window = index
                entry.window_count = #windows
                entry.buffer_name = vim.api.nvim_buf_get_name(buffer)
                entry.view = vim.api.nvim_win_call(window, vim.fn.winsaveview)
                views[#views + 1] = entry
            end
        end
    end
    return { views = views, quickfix = quickfix, tab_count = #tabs }
end

local function fingerprint(file)
    local ok, lines = pcall(vim.fn.readfile, file, "b")
    return ok and vim.fn.sha256(table.concat(lines, "\n")) or nil
end

local function write_sidecar(path, saved)
    local temporary = path .. "." .. vim.uv.hrtime()
    local ok, err = pcall(function()
        assert(vim.fn.writefile({ vim.json.encode(saved) }, temporary) == 0, "could not write " .. temporary)
        assert(vim.uv.fs_rename(temporary, path))
    end)
    if not ok then
        vim.uv.fs_unlink(temporary)
        error(err)
    end
end

local function has_file_buffers()
    for _, buffer in ipairs(vim.api.nvim_list_bufs()) do
        local options = vim.bo[buffer]
        if options.buflisted and options.buftype == "" and vim.api.nvim_buf_get_name(buffer) ~= ""
            and not vim.tbl_contains({ "gitcommit", "gitrebase", "jj" }, options.filetype) then
            return true
        end
    end
    return false
end

function M.save(persistence, automatic)
    local saved = capture()
    local has_views = #saved.views > 0
    if automatic and not has_views and not has_file_buffers() then
        return false
    end

    local file = persistence.current()
    local options = vim.o.sessionoptions
    if has_views then
        -- The native session needs a split for each view, including quickfix.
        vim.opt.sessionoptions:append("blank")
    end
    local ok, err = pcall(vim.cmd, "mksession! " .. vim.fn.fnameescape(file))
    vim.o.sessionoptions = options
    if not ok then
        error(err)
    end
    if has_views then
        saved.session_hash = assert(fingerprint(file), "could not read the saved session " .. file)
        write_sidecar(M.sidecar(file), saved)
    else
        vim.fn.delete(M.sidecar(file))
    end
    return true
end

local function is_placeholder(window, item)
    local buffer = vim.api.nvim_win_get_buf(window)
    local name = vim.api.nvim_buf_get_name(buffer)
    if vim.bo[buffer].modified then
        return false
    end
    if name == "" then
        return vim.bo[buffer].buftype == "" and vim.api.nvim_buf_line_count(buffer) == 1
            and vim.api.nvim_buf_get_lines(buffer, 0, 1, false)[1] == ""
    end
    if item.kind == "log" then
        return vim.bo[buffer].buftype == "quickfix"
    end
    if item.buffer_name then
        return name == item.buffer_name and (vim.bo[buffer].buftype ~= "" or vim.fn.filereadable(name) == 0)
    end
    if item.kind == "tree" then
        return vim.fs.basename(name):match("^NvimTree_%d+$") and vim.fn.filereadable(name) == 0
    end
    -- Older sidecars did not record the pager buffer's name. Only reuse a
    -- missing Neovim temp file, never an ordinary file restored by the session.
    return name:match("[/\\]nvim%.[^/\\]+[/\\][^/\\]+[/\\]%d+$") and vim.fn.filereadable(name) == 0
end

local function restore_view(window, item, quickfix_buffer)
    assert(is_placeholder(window, item), "target window no longer contains a placeholder")
    vim.api.nvim_win_call(window, function()
        if item.kind == "log" then
            assert(quickfix_buffer, "Git log results are missing")
            vim.api.nvim_win_set_buf(window, quickfix_buffer)
        elseif item.kind == "tree" then
            require("config.tree_session").restore(window, item.tree)
        else
            require("config.fugitive.smartlog").restore(window, item.result)
        end
        vim.fn.winrestview(item.view)
    end)
end

function M.restore(file)
    local path = M.sidecar(file)
    if vim.fn.filereadable(path) == 0 then
        return
    end
    local ok, saved = pcall(function()
        return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
    end)
    if not ok or type(saved) ~= "table" or type(saved.views) ~= "table" then
        vim.notify("Could not read editor views for " .. file, vim.log.levels.WARN)
        return
    end

    local tabs = vim.api.nvim_list_tabpages()
    if (saved.session_hash and saved.session_hash ~= fingerprint(file))
        or (saved.tab_count and saved.tab_count ~= #tabs) then
        vim.notify("Saved views do not match the native session " .. file, vim.log.levels.WARN)
        return
    end

    local current_window = vim.api.nvim_get_current_win()
    local current_tab = vim.api.nvim_get_current_tabpage()
    local restore = {}
    local active_tree
    local needs_quickfix = false
    for _, item in ipairs(saved.views) do
        local tab = tabs[item.tab]
        local windows = tab and split_windows(tab) or {}
        local window = windows[item.window]
        if window and (not item.window_count or item.window_count == #windows) and is_placeholder(window, item) then
            local target = { window = window, item = item }
            if item.kind == "tree" and tab == current_tab then
                active_tree = target
            else
                restore[#restore + 1] = target
            end
            needs_quickfix = needs_quickfix or item.kind == "log"
        else
            vim.notify(("Skipped a saved view in tab %d, split %d because its window changed")
                :format(item.tab, item.window), vim.log.levels.WARN)
        end
    end
    -- nvim-tree has one shared explorer. Populate the active tab last.
    if active_tree then
        restore[#restore + 1] = active_tree
    end
    for _, target in ipairs(restore) do
        if target.item.kind == "tree" then
            require("config.tree_session").prepare(target.window)
        end
    end
    local quickfix_buffer
    if needs_quickfix and saved.quickfix then
        local restored, result = pcall(require("config.fugitive.log_session").restore, saved.quickfix)
        if restored then
            quickfix_buffer = result
        else
            vim.notify("Could not restore Git log: " .. tostring(result), vim.log.levels.WARN)
        end
    end
    for _, target in ipairs(restore) do
        local restored, err = pcall(restore_view, target.window, target.item, quickfix_buffer)
        if not restored then
            vim.notify("Could not restore editor view: " .. tostring(err), vim.log.levels.WARN)
        end
    end
    if vim.api.nvim_win_is_valid(current_window) then
        vim.api.nvim_set_current_win(current_window)
    end
end

function M.setup(persistence)
    persistence.current = session_file
    persistence.save = function()
        return M.save(persistence, vim.v.exiting ~= vim.NIL)
    end
    persistence.select = function()
        M.select(persistence, "Select a session: ", function(item)
            -- chdir() changes the narrowest active scope. Session keys use :cd.
            vim.cmd("cd " .. vim.fn.fnameescape(item.directory))
            persistence.fire("LoadPre")
            vim.cmd("silent! source " .. vim.fn.fnameescape(item.file))
            persistence.fire("LoadPost")
        end)
    end

    local group = vim.api.nvim_create_augroup("smartlog_sessions", { clear = true })
    local pending
    vim.api.nvim_create_autocmd("SessionLoadPost", {
        group = group,
        callback = function()
            local file = vim.v.this_session
            if file == "" or pending == file then
                return
            end
            pending = file
            vim.schedule(function()
                if pending == file then
                    pending = nil
                    M.restore(file)
                end
            end)
        end,
    })
end

return M
