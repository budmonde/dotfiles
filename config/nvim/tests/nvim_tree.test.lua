local script_path = debug.getinfo(1, "S").source:sub(2)
local nvim_root = vim.fs.dirname(vim.fs.dirname(script_path))
local tree_root = vim.fs.joinpath(vim.fn.stdpath("data"), "lazy", "nvim-tree.lua")

assert(vim.uv.fs_stat(tree_root), "nvim-tree is not installed at " .. tree_root)
vim.opt.runtimepath:prepend(nvim_root)
vim.opt.runtimepath:prepend(tree_root)
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

require("nvim-tree").setup({
    sync_root_with_cwd = true,
    respect_buf_cwd = true,
    git = { enable = false },
    filesystem_watchers = { enable = false },
    actions = {
        open_file = { window_picker = { picker = require("config.fugitive.nvim_tree").pick_window } },
    },
})

local api = require("nvim-tree.api")
local tree_actions = require("config.fugitive.nvim_tree")
local labels = require("config.tab_labels")
require("config.tree_session").setup()
local fixture = vim.fn.tempname()
vim.fn.mkdir(fixture .. "/first", "p")
vim.fn.mkdir(fixture .. "/second", "p")
local original_path = fixture .. "/first/original.txt"
local opened_path = fixture .. "/second/opened.txt"
vim.fn.writefile({ "original" }, original_path)
vim.fn.writefile({ "opened" }, opened_path)

local function open_file()
    assert(vim.fn.search("opened\\.txt$", "w") > 0, "fixture file is absent from tree")
    local node = api.tree.get_node_under_cursor()
    assert(node and node.absolute_path == opened_path, "wrong tree node selected")
    api.node.open.edit()
end

local ok, err = pcall(function()
    vim.cmd.edit(original_path)
    local first_tab = vim.api.nvim_get_current_tabpage()
    local first_window = vim.api.nvim_get_current_win()
    local original_buffer = vim.api.nvim_get_current_buf()
    api.tree.open()
    vim.cmd("wincmd p")
    vim.cmd.tabedit(fixture .. "/second")
    local second_tab = vim.api.nvim_get_current_tabpage()
    local tree_window = vim.api.nvim_get_current_win()
    assert(#vim.api.nvim_tabpage_list_wins(second_tab) == 1, "expected a directory-only tab")

    -- Split requests must create only one editor alongside the tree.
    for orientation, open in pairs({ row = api.node.open.vertical, col = tree_actions.open_horizontal }) do
        assert(vim.fn.search("opened\\.txt$", "w") > 0)
        open()
        assert(vim.api.nvim_buf_get_name(0) == opened_path, "split did not open the selected file")
        assert(#vim.api.nvim_tabpage_list_wins(second_tab) == 2, "split left an extra empty editor")
        assert(vim.fn.winlayout()[1] == orientation, "the split opened in the wrong direction")
        vim.cmd.close()
    end

    vim.api.nvim_set_current_tabpage(first_tab)
    api.tree.open()
    vim.api.nvim_set_current_tabpage(second_tab)
    assert(vim.fn.search("opened\\.txt$", "w") > 0)
    tree_actions.open_without_picker()
    assert(vim.api.nvim_get_current_tabpage() == second_tab, "no-picker open jumped to the first tab")
    assert(vim.api.nvim_buf_get_name(0) == opened_path, "no-picker open missed the selected file")
    assert(vim.api.nvim_win_get_buf(first_window) == original_buffer, "no-picker open replaced the first tab's file")
    vim.cmd.close()

    -- Remember an editing window in the first tab, then return to the lone tree.
    vim.api.nvim_set_current_tabpage(first_tab)
    api.tree.open()
    vim.api.nvim_set_current_tabpage(second_tab)
    open_file()

    assert(vim.api.nvim_get_current_tabpage() == second_tab, "opening a file jumped to the first tab")
    assert(vim.api.nvim_buf_get_name(0) == opened_path, "selected file was not opened")
    assert(vim.api.nvim_win_get_buf(first_window) == original_buffer, "first tab's buffer was replaced")
    assert(#vim.api.nvim_tabpage_list_wins(second_tab) == 2, "expected tree and editing windows")
    assert(vim.bo[vim.api.nvim_win_get_buf(tree_window)].filetype == "NvimTree", "tree was replaced")
    local tree_name = vim.fn.fnamemodify(fixture .. "/second", ":t")
    vim.fn.mkdir(fixture .. "/second/nested", "p")
    vim.cmd.edit(fixture .. "/second/nested/child.txt")
    assert(labels.format("fallback", { tabnr = 2 }) == tree_name .. "  child.txt", "file title used its parent instead of the tree root")
    api.tree.focus()
    api.tree.change_root(fixture .. "/second/nested")
    vim.cmd("wincmd p")
    assert(labels.format("fallback", { tabnr = 2 }) == "nested  child.txt", "file title did not follow tree root changes")
    api.tree.focus()
    api.tree.change_root(fixture .. "/second")
    vim.cmd("wincmd p")

    -- Reuse the same editing window on subsequent opens.
    local editing_window = vim.api.nvim_get_current_win()
    api.tree.focus()
    open_file()
    assert(vim.api.nvim_get_current_win() == editing_window, "existing editing window was not reused")
    assert(#vim.api.nvim_tabpage_list_wins(second_tab) == 2, "opening again created an extra window")

    -- Preserve cancellation when the user has multiple editing windows.
    vim.cmd.vnew()
    api.tree.focus()
    local getcharstr = vim.fn.getcharstr
    vim.fn.getcharstr = function() return "\027" end
    local picker_ok, picked = pcall(require("config.fugitive.nvim_tree").pick_window)
    vim.fn.getcharstr = getcharstr
    assert(picker_ok and picked == nil, "cancelling the picker should not choose a window")
    assert(vim.api.nvim_get_current_win() == tree_window, "cancelling moved focus")
end)

vim.cmd("silent! tabonly!")
vim.cmd("silent! only!")
vim.cmd("enew!")
vim.fn.delete(fixture, "rf")
assert(ok, err)
print("nvim-tree: tab-scoped file opening and picker cancellation passed")
