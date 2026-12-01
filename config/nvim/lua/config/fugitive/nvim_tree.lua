local M = {}

local nvim_tree_api = require("nvim-tree.api")
local nvim_tree_config = require("nvim-tree.config")
local repository = require("config.fugitive.repository")
local review = require("config.fugitive.review")

local ReviewDecorator = nvim_tree_api.Decorator:extend()
local review_git_icons = {
    M = { name = "unstaged", fallback = "M" },
    A = { name = "untracked", fallback = "*" },
    R = { name = "renamed", fallback = ">" },
    D = { name = "deleted", fallback = "-" },
    C = { name = "renamed", fallback = ">" },
}

function ReviewDecorator:new()
    self.enabled = true
    self.highlight_range = "none"
    self.icon_placement = "right_align"
end

function ReviewDecorator:icons(node)
    local marker, in_review, deleted = review.marker(node.absolute_path)
    if not in_review then
        return
    end
    local git = nvim_tree_config.g.git
    if not marker or (marker == "Δ" and (not git.show_on_dirs or (node.open and not git.show_on_open_dirs))) then
        return { { str = " ", hl = {} } }
    end
    local git_icon = review_git_icons[marker]
    local glyphs = nvim_tree_config.g.renderer.icons.glyphs.git
    local icon = git_icon and glyphs[git_icon.name] or marker
    if git_icon and marker == "A" and icon == "?" then
        icon = git_icon.fallback
    end
    if vim.fn.strdisplaywidth(icon) ~= 1 then
        icon = git_icon and git_icon.fallback or "~"
    end
    return { { str = icon, hl = { deleted and "Removed" or "Changed" } } }
end

M.ReviewDecorator = ReviewDecorator

local function usable_windows(tree_window)
    local exclusions = nvim_tree_config.g.actions.open_file.window_picker.exclude
    return vim.tbl_filter(function(window)
        local window_config = vim.api.nvim_win_get_config(window)
        if window == tree_window or window_config.relative ~= "" or not window_config.focusable then
            return false
        end

        local buffer = vim.api.nvim_win_get_buf(window)
        for option, excluded_values in pairs(exclusions) do
            local ok, value = pcall(vim.api.nvim_get_option_value, option, { buf = buffer })
            if ok and vim.tbl_contains(excluded_values, value) then
                return false
            end
        end
        return true
    end, vim.api.nvim_tabpage_list_wins(0))
end

local function restore_picker(saved_options, laststatus)
    for window, options in pairs(saved_options) do
        if vim.api.nvim_win_is_valid(window) then
            vim.api.nvim_set_option_value("statusline", options.statusline, { win = window })
            vim.api.nvim_set_option_value("winhl", options.winhl, { win = window })
        end
    end
    vim.o.laststatus = laststatus
    vim.api.nvim_echo({ { "" } }, false, {})
    vim.cmd("redraw")
end

local function pick_window(windows)
    local chars = nvim_tree_config.g.actions.open_file.window_picker.chars
    if #windows > #chars then
        vim.notify("Too many windows for the nvim-tree window picker", vim.log.levels.ERROR)
        return nil
    end

    local choices = {}
    local saved_options = {}
    local previous_laststatus = vim.o.laststatus
    vim.o.laststatus = 2

    for index, window in ipairs(windows) do
        local char = chars:sub(index, index)
        choices[char] = window
        saved_options[window] = {
            statusline = vim.api.nvim_get_option_value("statusline", { win = window }),
            winhl = vim.api.nvim_get_option_value("winhl", { win = window }),
        }
        vim.api.nvim_set_option_value("statusline", "%=" .. char .. "%=", { win = window })
        vim.api.nvim_set_option_value(
            "winhl",
            "StatusLine:NvimTreeWindowPicker,StatusLineNC:NvimTreeWindowPicker",
            { win = window }
        )
    end

    vim.cmd("redraw")
    vim.api.nvim_echo({ { "Pick window: " } }, false, {})
    local ok, response = pcall(vim.fn.getcharstr)
    restore_picker(saved_options, previous_laststatus)

    if not ok then
        return nil
    end
    return choices[response:upper()]
end

local function select_window(tree_window, empty)
    local windows = usable_windows(tree_window)
    if #windows == 0 then
        return empty()
    elseif #windows == 1 then
        return windows[1]
    end
    return pick_window(windows)
end

local function target_window(tree_window)
    return select_window(tree_window, function()
        vim.cmd("rightbelow vnew")
        return vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    end)
end

-- Share the tab-scoped picker with ordinary nvim-tree file opens.
function M.pick_window()
    return select_window(vim.api.nvim_get_current_win(), function()
        -- An invalid target lets nvim-tree create the requested split itself.
        return 0
    end)
end

function M.open_without_picker()
    -- The pinned version falls back to the last target even in another tab.
    local lib = require("nvim-tree.lib")
    local tree_window = vim.api.nvim_get_current_win()
    if not vim.tbl_contains(usable_windows(tree_window), lib.target_winid) then
        lib.set_target_win()
    end
    nvim_tree_api.node.open.no_window_picker()
end

function M.open_horizontal()
    local tree_window = vim.api.nvim_get_current_win()
    local node = nvim_tree_api.tree.get_node_under_cursor()
    if not node or node.nodes or #usable_windows(tree_window) > 0 then
        nvim_tree_api.node.open.horizontal()
        return
    end

    -- nvim-tree's no-target fallback always splits vertically. Supply the
    -- horizontal editor and use the ordinary open action to fill it.
    vim.cmd("belowright new")
    vim.api.nvim_set_current_win(tree_window)
    nvim_tree_api.node.open.edit(node)
end

local function use_repository_context(window, git_dir, buffer)
    vim.api.nvim_set_current_win(window)
    buffer = buffer or vim.api.nvim_create_buf(false, false)
    vim.bo[buffer].bufhidden = "wipe"
    vim.b[buffer].git_dir = git_dir
    vim.api.nvim_win_set_buf(window, buffer)
end

local function open_selected_view(split_command, curwin_command)
    local git_dir = repository.selected_git_dir()
    if not git_dir then
        return
    end

    local window, context_buffer = target_window(vim.api.nvim_get_current_win())
    if not window then
        return
    end

    if context_buffer then
        use_repository_context(window, git_dir, context_buffer)
        repository.run_with_git_dir(git_dir, curwin_command)
    else
        vim.api.nvim_set_current_win(window)
        repository.run_with_git_dir(git_dir, split_command)
    end
end

function M.open_selected_status()
    open_selected_view("belowright Git", "Git ++curwin")
end

function M.open_selected_smartlog()
    open_selected_view("belowright Git -p sl", "Git ++curwin -p sl")
end

function M.diff_selected_file()
    local node = nvim_tree_api.tree.get_node_under_cursor()
    if not node or vim.fn.filereadable(node.absolute_path) == 0 or not repository.selected_git_dir(node) then
        return
    end

    local tree_window = vim.api.nvim_get_current_win()
    nvim_tree_api.node.open.edit(node)
    if vim.api.nvim_get_current_win() ~= tree_window then
        review.diff_file()
    end
end

function M.open_selected_log()
    local git_dir = repository.selected_git_dir()
    if not git_dir then
        return
    end

    local tree_window = vim.api.nvim_get_current_win()
    local window, context_buffer = target_window(tree_window)
    if not window then
        return
    end

    use_repository_context(window, git_dir, context_buffer)

    local ok, error_message = pcall(vim.cmd, "Gclog --all")
    if not ok then
        vim.notify(error_message, vim.log.levels.ERROR)
    end
end

return M
