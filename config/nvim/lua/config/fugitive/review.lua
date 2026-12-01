local repository = require("config.fugitive.repository")
local M = {}
local active
local namespace = vim.api.nvim_create_namespace("dotfiles_git_review")
local diff = vim.text and vim.text.diff or vim.diff

local function git(root, args, callback, stdin)
    return vim.system(vim.list_extend({ "git", "-C", root }, args), {
        stdin = stdin,
        env = { GIT_OPTIONAL_LOCKS = "0" },
    }, callback and vim.schedule_wrap(callback) or nil)
end

local function relative_path(state, path)
    local relative = vim.fs.relpath(state.root, path)
    if relative then
        return relative
    end
    -- A tree can be opened through a different directory symlink than the buffer.
    -- Resolve its parent so a tracked symlink keeps its own name.
    local parent = vim.fs.dirname(path)
    local physical = state.parents[parent]
    if physical == nil then
        physical = vim.uv.fs_realpath(parent) or false
        state.parents[parent] = physical
    end
    if physical then
        return vim.fs.relpath(state.root, vim.fs.joinpath(physical, vim.fs.basename(path)))
    end
end

local function buffer_path(state, buf)
    if vim.bo[buf].buftype ~= "" then
        return nil
    end
    local name = vim.api.nvim_buf_get_name(buf)
    if name ~= "" then
        local dir = vim.fn.FugitiveExtractGitDir(name)
        if dir == state.git_dir or (dir ~= "" and vim.uv.fs_realpath(dir) == state.git_dir) then
            return relative_path(state, name)
        end
    end
end

local function mark_range(buf, row, count, text, highlight)
    if count > 0 then
        vim.api.nvim_buf_set_extmark(buf, namespace, row, 0, {
            end_row = row + count - 1,
            sign_text = text,
            sign_hl_group = highlight,
            priority = 5,
        })
    end
end

local function signs(state, buf)
    if not vim.api.nvim_buf_is_loaded(buf) then
        return
    end
    local path = buffer_path(state, buf)
    if not path then
        if vim.b[buf].dotfiles_git_review then
            vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
            vim.b[buf].dotfiles_git_review = nil
        end
        return
    end

    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    vim.b[buf].dotfiles_git_review = state.label
    local entry = state.files[path]
    if (entry and entry.status == "D") or (not entry and not vim.bo[buf].modified) then
        return
    end
    local source = entry and entry.from or path
    local original = state.blobs[source]
    if entry and entry.status == "A" then
        original = ""
    elseif original == nil then
        state.blobs[source] = false
        local spec = state.base .. ":" .. source
        git(state.root, { "cat-file", "--batch", "-z" }, function(result)
            if active ~= state then
                return
            end
            local output = result.stdout
            if result.code ~= 0 then
                state.blobs[source] = nil
                vim.notify(vim.trim(result.stderr), vim.log.levels.ERROR)
                return
            elseif output == spec .. " missing\n" then
                if entry then
                    vim.notify("Missing review baseline: " .. spec, vim.log.levels.ERROR)
                end
            else
                local header = output:match("^%x+ blob %d+\n()")
                if header then
                    state.blobs[source] = output:sub(header, -2)
                end
            end
            signs(state, buf)
        end, spec .. "\0")
        return
    end
    if original == false or original:find("\0", 1, true) then
        return
    end
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local current = table.concat(lines, "\n")
    if vim.bo[buf].endofline and (current ~= "" or vim.api.nvim_buf_call(buf, vim.fn.wordcount).bytes > 0) then
        current = current .. "\n"
    end
    if current:find("\0", 1, true) then
        return
    end

    for _, hunk in ipairs(diff(original:gsub("\r\n", "\n"), current, {
        result_type = "indices",
        algorithm = "histogram",
    })) do
        local _, old_count, start, new_count = unpack(hunk)
        local row = math.max(0, start - 1)
        if new_count == 0 then
            mark_range(buf, row, 1, "-", "Removed")
        else
            local changed = math.min(old_count, new_count)
            mark_range(buf, row, changed, "~", "Changed")
            mark_range(buf, row + changed, new_count - changed, "+", "Added")
        end
    end
end

local function update_windows(state)
    local seen = {}
    for _, win in ipairs(vim.api.nvim_list_wins()) do
        local buf = vim.api.nvim_win_get_buf(win)
        if not seen[buf] then
            seen[buf] = true
            signs(state, buf)
        end
    end
    vim.cmd.redrawstatus()
end

local function redraw_tree()
    local api = package.loaded["nvim-tree.api"]
    if api and api.tree.is_visible() then
        -- The pinned tree API only exposes a full filesystem and Git reload.
        local explorer = require("nvim-tree.core").get_explorer()
        if explorer then
            explorer.renderer:draw()
        end
    end
end

local function add_directories(directories, path, deleted)
    local directory = vim.fs.dirname(path)
    while directory and directory ~= "." do
        if directories[directory] or directories[directory] == deleted then
            break
        end
        directories[directory] = deleted
        directory = vim.fs.dirname(directory)
    end
end

local function refresh(state)
    state.scan = state.scan + 1
    local scan = state.scan
    git(state.root, { "diff", "--no-ext-diff", "--name-status", "-z", "--find-renames", state.base, "--" }, function(result)
        if active ~= state or scan ~= state.scan then
            return
        end
        if result.code ~= 0 then
            vim.notify(vim.trim(result.stderr), vim.log.levels.WARN)
            return
        end

        local files, directories = {}, {}
        local fields = vim.split(result.stdout, "\0", { plain = true })
        local index = 1
        while index < #fields do
            local status, path = fields[index]:sub(1, 1), fields[index + 1]
            index = index + 2
            local from
            if status == "R" or status == "C" then
                from = path
                add_directories(directories, from, false)
                path = fields[index]
                index = index + 1
            end
            files[path] = { from = from, status = status }
            add_directories(directories, path, status == "D")
        end
        local tree_changed = not vim.deep_equal(state.files, files) or not vim.deep_equal(state.directories, directories)
        state.files, state.directories = files, directories
        state.parents = {}
        update_windows(state)
        if tree_changed then
            redraw_tree()
        end
    end)
end

function M.marker(path)
    if active then
        local relative = relative_path(active, path)
        local file = active.files[relative]
        if file then
            return file.status, true, file.status == "D"
        end
        local deleted = active.directories and active.directories[relative]
        return deleted ~= nil and "Δ" or nil, relative ~= nil, deleted
    end
end

function M.statusline()
    return vim.b.dotfiles_git_review or ""
end

local function diff_added_file(state)
    local file_window = vim.api.nvim_get_current_win()
    vim.cmd("leftabove vnew")
    vim.bo.buftype = "nofile"
    vim.bo.bufhidden = "wipe"
    vim.bo.modifiable = false
    vim.bo.buflisted = false
    vim.b.tab_title = require("config.fugitive.titles").for_repository(state.git_dir, "absent from review base")
    vim.cmd.diffthis()
    vim.api.nvim_set_current_win(file_window)
    vim.cmd.diffthis()
end

function M.diff_file()
    local state = active
    local path = state and buffer_path(state, 0)
    if not path then
        vim.cmd.Gvdiffsplit({ args = { "HEAD" }, bang = true })
        return
    end
    if not state.directories then
        vim.notify("Git review is still loading", vim.log.levels.INFO)
        return
    end
    local entry = state.files[path]
    if entry and entry.status == "D" then
        vim.notify("File is deleted in this comparison; see :GitReviewFiles", vim.log.levels.INFO)
        return
    elseif entry and entry.status == "A" then
        diff_added_file(state)
        return
    end
    if not entry then
        local tracked = git(state.root, { "--literal-pathspecs", "ls-files", "-z", "--", path }):wait()
        if tracked.code ~= 0 then
            vim.notify(vim.trim(tracked.stderr), vim.log.levels.ERROR)
            return
        elseif tracked.stdout == "" then
            vim.notify("File is outside the tracked comparison", vim.log.levels.INFO)
            return
        end
    end
    local source = entry and entry.from or path
    vim.cmd.Gvdiffsplit({ args = { state.base .. ":" .. vim.fn.fnameescape(source) }, bang = true })
end

local function stop()
    active = nil
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
        if vim.b[buf].dotfiles_git_review then
            vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
            vim.b[buf].dotfiles_git_review = nil
        end
    end
    redraw_tree()
    vim.cmd.redrawstatus()
end

local function start(ref)
    local git_dir = vim.fn.FugitiveGitDir()
    if vim.bo.filetype == "NvimTree" then
        git_dir = repository.selected_git_dir()
        if not git_dir then
            return
        end
    end
    local root = vim.fn.FugitiveWorkTree(git_dir)
    if root == "" then
        vim.notify("Git review needs a working tree", vim.log.levels.WARN)
        return
    end
    local result = git(root, { "rev-parse", "--verify", "--end-of-options", ref .. "^{commit}" }):wait()
    if result.code ~= 0 then
        vim.notify("Cannot resolve review base: " .. ref, vim.log.levels.WARN)
        return
    end
    git_dir = vim.uv.fs_realpath(git_dir) or git_dir
    if active then
        stop()
    end
    active = {
        root = vim.uv.fs_realpath(root) or root,
        parents = {},
        pending = {},
        git_dir = git_dir,
        base = vim.trim(result.stdout),
        label = ref .. " → working tree",
        files = {},
        blobs = {},
        scan = 0,
    }
    refresh(active)
end

local function show_changes()
    if not active then
        vim.notify("Start a comparison with :GitReview <base>", vim.log.levels.WARN)
        return
    end
    repository.run_with_git_dir(active.git_dir, "Git -p diff --no-ext-diff " .. active.base .. " --")
end

function M.setup(group)
    vim.api.nvim_create_user_command("GitReview", function(args) start(args.args) end, {
        nargs = 1,
        desc = "Compare the working tree against a Git revision",
        complete = "customlist,fugitive#EditComplete",
    })
    vim.api.nvim_create_user_command("GitReviewOff", stop, { desc = "Clear Git review markers" })
    vim.api.nvim_create_user_command("GitReviewFiles", show_changes, { desc = "Show the full Git review diff" })
    vim.api.nvim_create_autocmd({ "BufWinEnter", "BufFilePost" }, {
        group = group,
        callback = function(args)
            if active then
                signs(active, args.buf)
            end
        end,
    })
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        group = group,
        callback = function(args)
            local state, buf = active, args.buf
            if not state or state.pending[buf] then
                return
            end
            state.pending[buf] = true
            vim.defer_fn(function()
                state.pending[buf] = nil
                if active == state then
                    signs(state, buf)
                end
            end, 40)
        end,
    })
    vim.api.nvim_create_autocmd({ "BufWritePost", "FocusGained" }, {
        group = group,
        callback = function(args)
            if active and (args.event == "FocusGained" or buffer_path(active, args.buf)) then
                refresh(active)
            end
        end,
    })
    vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "FugitiveChanged",
        callback = function()
            if active then
                refresh(active)
            end
        end,
    })
end

return M
