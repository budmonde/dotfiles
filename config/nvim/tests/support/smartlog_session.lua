local script = debug.getinfo(1, "S").source:sub(2)
local stage = assert(vim.env.SMARTLOG_SESSION_STAGE)
local trees = stage:find("tree", 1, true)
local nvim_root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(script)))
vim.opt.runtimepath:prepend(nvim_root)
for _, plugin in ipairs({ "vim-fugitive", "persistence.nvim", "nvim-tree.lua", "nvim-web-devicons" }) do
    vim.opt.runtimepath:prepend(vim.fs.joinpath(vim.fn.stdpath("data"), "lazy", plugin))
end
vim.cmd.runtime("plugin/fugitive.vim")
vim.cmd.source(vim.fs.joinpath(vim.fs.dirname(nvim_root), "vim", "plugin", "fugitive.vim"))
vim.g.enable_session = 1
vim.g.mapleader = ","
package.loaded.lazy = {
    setup = function(plugins)
        for _, plugin in ipairs(plugins) do
            if plugin[1] == "tpope/vim-fugitive" or plugin[1] == "folke/persistence.nvim" or (trees and plugin[1] == "nvim-tree/nvim-tree.lua") then
                plugin.config()
            end
        end
    end,
}
require("config.lazy")
local persistence = require("persistence")
local session = require("config.session")
local root = assert(vim.env.SMARTLOG_SESSION_FIXTURE)
local only = stage:find("only", 1, true)
local logs = stage:find("logs", 1, true)
local file = persistence.current()

if stage == "quit-empty" then
    assert(vim.fn.filereadable(file) == 1, "expected an existing session")
    vim.cmd("qa!")
end

if stage == "occupied-tree" or stage == "stale-tree" then
    persistence.stop()
    local notice
    vim.notify = function(message) notice = message end
    if stage == "stale-tree" then
        vim.fn.writefile({ '" native session changed after the sidecar was written' }, file, "a")
    end
    persistence.load()
    local buffer
    if stage == "occupied-tree" then
        vim.cmd.edit(root .. "/first/original.txt")
        buffer = vim.api.nvim_get_current_buf()
    end
    assert(vim.wait(2000, function() return notice ~= nil end), "restore did not report a mismatch")
    if stage == "occupied-tree" then
        assert(notice:find("because its window changed", 1, true), notice)
        assert(vim.api.nvim_get_current_buf() == buffer, "restore replaced a real file")
    else
        assert(notice:find("do not match", 1, true), notice)
    end
    vim.cmd("qa!")
end

local function open(repo, current_window)
    vim.b.git_dir = repo .. "/.git"
    vim.cmd.Git({ args = { (current_window and "++curwin " or "") .. "-p sl --grep='smartlog commit'" } })
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
end

local function tree_windows()
    local found = {}
    for tabnr, tab in ipairs(vim.api.nvim_list_tabpages()) do
        for _, window in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
            local buffer = vim.api.nvim_win_get_buf(window)
            if vim.bo[buffer].filetype == "NvimTree" then
                found[#found + 1] = { tab = tabnr, window = window, buffer = buffer }
            end
        end
    end
    return found
end
local function open_tree(repo)
    vim.cmd.lcd(vim.fn.fnameescape(repo))
    local api = require("nvim-tree.api")
    api.tree.open({ path = repo })
    local node = api.tree.get_node_under_cursor()
    while node and node.parent do
        node = node.parent
    end
    api.node.expand(node, { expand_until = function(_, node)
        return node.absolute_path:find(repo .. "/nested", 1, true) == 1
    end })
    assert(vim.fn.search("child.txt", "w") > 0)
end

if stage:find("save", 1, true) == 1 then
    if only and trees then
        open_tree(root .. "/first")
        vim.cmd.only()
    elseif only then
        open(root .. "/first", true)
    else
        vim.cmd.edit(root .. "/first/original.txt")
        open(root .. "/first", false)
        if trees then
            open_tree(root .. "/first")
        end
        vim.cmd.tabnew()
        open(root .. "/second", true)
        vim.b.smartlog_session = nil -- An already-open view from before the fix.
        if trees then
            open_tree(root .. "/second")
            assert(vim.fn.getcwd() == root .. "/second", "fixture did not change the window directory")
            assert(persistence.current() == file, "session name followed a window-local directory")
            vim.opt.sessionoptions:remove("blank")
        end
        if logs then
            vim.cmd.tabnew()
            vim.b.git_dir = root .. "/first/.git"
            vim.cmd.Gclog({ args = { "--all --grep='smartlog commit'" } })
            vim.cmd.copen()
            vim.fn.setqflist({}, "a", { idx = 2 })
            vim.api.nvim_win_set_cursor(0, { 2, 0 })
            local list = vim.fn.getqflist({ items = 0, idx = 0, title = 0 })
            local expected = { count = #list.items, idx = list.idx, title = list.title,
                filename = vim.api.nvim_buf_get_name(list.items[2].bufnr) }
            vim.fn.writefile({ vim.json.encode(expected) }, root .. "/expected-log.json")
        end
        if trees then
            vim.api.nvim_set_current_tabpage(vim.api.nvim_list_tabpages()[1])
            open_tree(root .. "/first")
        end
        -- Exercise the manual save mapping too, then require exit to save again.
        vim.fn.maparg(",ss", "n", false, true).callback()
        assert(vim.fn.filereadable(session.sidecar(file)) == 1, "manual save omitted smartlogs")
        if trees then
            assert(not vim.tbl_contains(vim.opt.sessionoptions:get(), "blank"), "save changed the user's session options")
        end
        vim.fn.delete(file)
        vim.fn.delete(session.sidecar(file))
    end
    if trees then
        local expected = {}
        for _, item in ipairs(tree_windows()) do
            expected[#expected + 1] = { tab = item.tab, root = vim.b[item.buffer].tab_title.directory,
                width = vim.api.nvim_win_get_width(item.window), cursor = vim.api.nvim_win_get_cursor(item.window) }
        end
        vim.fn.writefile({ vim.json.encode(expected) }, root .. (only and "/expected-tree-only.json" or "/expected-trees.json"))
    end
    vim.cmd("qa!")
else
    assert(vim.fn.filereadable(file) == 1, "automatic exit did not save the session")
    if stage == "select-legacy" then
        local path = session.sidecar(file)
        local saved = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
        saved.session_hash = nil
        saved.tab_count = nil
        for _, item in ipairs(saved.views) do
            item.kind = nil
            item.buffer_name = nil
            item.window_count = nil
        end
        vim.fn.writefile({ vim.json.encode(saved) }, path)
    end
    if stage == "select-legacy" then
        vim.cmd.cd(vim.fn.fnameescape(root))
        vim.cmd.lcd(vim.fn.fnameescape(root .. "/second"))
        vim.ui.select = function(items, _, callback)
            assert(#items == 1 and items[1].file == file, "picker did not find the saved session")
            callback(items[1])
        end
        vim.fn.maparg(",sL", "n", false, true).callback()
    else
        persistence.load()
    end
    local function smartlogs()
        local found = {}
        for tabnr, tab in ipairs(vim.api.nvim_list_tabpages()) do
            for _, window in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
                local buffer = vim.api.nvim_win_get_buf(window)
                if vim.b[buffer].smartlog_session then
                    found[#found + 1] = { tab = tabnr, window = window, buffer = buffer }
                end
            end
        end
        return found
    end
    local count = trees and only and 0 or only and 1 or 2
    assert(vim.wait(2000, function()
        return #smartlogs() == count and (not trees or #tree_windows() == (only and 1 or 2))
    end), "smartlogs disappeared across restart")
    assert(#vim.api.nvim_list_tabpages() == (only and 1 or logs and 3 or 2), "tab layout changed")
    assert(#vim.api.nvim_tabpage_list_wins(vim.api.nvim_list_tabpages()[1]) == (only and 1 or trees and 3 or 2), "split layout changed")
    local selected = vim.api.nvim_get_current_win()
    if trees then
        local expected = vim.json.decode(table.concat(vim.fn.readfile(root .. (only and "/expected-tree-only.json" or "/expected-trees.json")), "\n"))
        for index, item in ipairs(tree_windows()) do
            local saved = expected[index]
            assert(vim.b[item.buffer].tab_title.directory == saved.root, "tree root changed")
            assert(vim.api.nvim_win_get_width(item.window) == saved.width, "tree width changed")
            assert(vim.deep_equal(vim.api.nvim_win_get_cursor(item.window), saved.cursor), "tree cursor changed")
            local lines = table.concat(vim.api.nvim_buf_get_lines(item.buffer, 0, -1, false), "\n")
            assert(lines:find("child.txt", 1, true), "expanded tree folders were lost")
        end
    end
    if trees then
        local node = require("nvim-tree.api").tree.get_node_under_cursor()
        assert(node.absolute_path == root .. "/first/nested/deeper/child.txt", "active tree uses another tab's explorer")
    end
    for _, item in ipairs(smartlogs()) do
        vim.api.nvim_win_call(item.window, function()
            local repo = root .. (item.tab == 1 and "/first" or "/second")
            assert(vim.b.smartlog_session.git_dir == repo .. "/.git", "restored the wrong repository")
            local lines = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
            assert(lines:find("Updated smartlog commit", 1, true), "session restored stale output")
            assert(not lines:find("Excluded commit", 1, true), "session lost its log filter")
            assert(vim.api.nvim_win_get_cursor(0)[1] == 2, "session lost its cursor position")
            assert(vim.b.tab_title.title == "smartlog" and not vim.bo.modifiable, "view customizations were lost")
            local mapping = vim.fn.maparg("R", "n", false, true)
            assert(mapping.buffer == 1 and mapping.callback, "restored smartlog lost its refresh mapping")
            mapping.callback()
            assert(vim.b.smartlog_session.git_dir == repo .. "/.git", "refresh lost restored repository")
        end)
    end
    assert(vim.api.nvim_get_current_win() == selected, "restore changed focus")
    if not trees then
        assert(vim.fn.getcwd() == root .. "/first", "restoring smartlogs changed the working directory")
    end
    if logs then
        local expected = vim.json.decode(table.concat(vim.fn.readfile(root .. "/expected-log.json"), "\n"))
        local list = vim.fn.getqflist({ items = 0, idx = 0, title = 0, context = 0 })
        assert(#list.items == expected.count and list.idx == expected.idx and list.title == expected.title, "log results or selection were lost")
        assert(vim.api.nvim_buf_get_name(list.items[2].bufnr) == expected.filename, "commit targets used stale buffer numbers")
        assert(list.context.tab_title.git_dir == root .. "/first/.git", "log lost its repository title")
        assert(vim.bo.buftype == "quickfix" and vim.api.nvim_win_get_cursor(0)[1] == 2, "log window or cursor were lost")
        assert(#vim.api.nvim_tabpage_list_wins(0) == 2, "restoring log created an extra split")
        assert(vim.fn.maparg("p", "n") ~= "", "log lost its preview mapping")
        vim.api.nvim_feedkeys("p", "xt", false)
        assert(vim.bo.buftype == "quickfix", "log preview did not return focus")
        local preview = vim.fn.win_getid(vim.fn.winnr("#"))
        assert(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(preview)) == expected.filename, "log preview opened the wrong commit")
        vim.api.nvim_win_set_buf(selected, vim.api.nvim_create_buf(true, false))
    end
    if not trees then
        for _, item in ipairs(smartlogs()) do
            vim.api.nvim_win_set_buf(item.window, vim.api.nvim_create_buf(true, false))
        end
        session.save(persistence)
        assert(vim.fn.filereadable(session.sidecar(file)) == 0, "saving without special views retained stale views")
    end
    persistence.stop()
    vim.cmd("qa!")
end
