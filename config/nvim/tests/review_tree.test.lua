local nvim_root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
vim.opt.runtimepath:prepend(nvim_root)
for _, plugin in ipairs({ "vim-fugitive", "gitsigns.nvim", "nvim-tree.lua", "nvim-web-devicons" }) do
    vim.opt.runtimepath:prepend(vim.fs.joinpath(vim.fn.stdpath("data"), "lazy", plugin))
end
vim.g.mapleader = ","
vim.o.columns = 100
vim.o.lines = 26
local init = table.concat(vim.fn.readfile(nvim_root .. "/init.vim"), "\n")
vim.o.signcolumn = assert(init:match("set signcolumn=(%S+)"))
vim.cmd.runtime("plugin/fugitive.vim")
require("gitsigns").setup()
package.loaded.lazy = {
    setup = function(plugins)
        for _, plugin in ipairs(plugins) do
            if plugin[1] == "nvim-tree/nvim-tree.lua" or plugin[1] == "tpope/vim-fugitive" then
                plugin.config()
            end
        end
    end,
}
require("config.lazy")
local api = require("nvim-tree.api")
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/retired", "p")
vim.fn.mkdir(root .. "/changed", "p")

local function git(...)
    local command = { "git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false" }
    local result = vim.system(vim.list_extend(command, { ... }), { cwd = root, text = true }):wait()
    assert(result.code == 0, result.stderr)
end

local function run()
    vim.cmd.cd(vim.fn.fnameescape(root))
    git("init", "-q")
    vim.fn.writefile({ "before", "keep", "last" }, "tracked.txt")
    vim.fn.writefile({ "retired" }, "retired/deleted.txt")
    vim.fn.writefile({ "old" }, "changed/child.txt")
    vim.fn.writefile({ "renamed file" }, "old name.txt")
    git("add", ".")
    git("commit", "-qm", "Base")
    git("branch", "review-base")
    vim.fn.writefile({ "after", "keep", "last" }, "tracked.txt")
    git("commit", "-qam", "Layer")
    vim.fn.writefile({ "after", "keep", "edit" }, "tracked.txt")
    vim.fn.delete("retired/deleted.txt")
    vim.fn.writefile({ "new" }, "changed/child.txt")
    git("mv", "old name.txt", "new name.txt")
    vim.fn.writefile({ "staged" }, "added.txt")
    git("add", "added.txt")
    vim.fn.writefile({ "untracked" }, "scratch.txt")

    vim.cmd.edit("tracked.txt")
    local editor = vim.api.nvim_get_current_win()
    api.tree.open()
    local tree = vim.api.nvim_get_current_win()
    local tree_buf = vim.api.nvim_get_current_buf()
    local function row_for(name)
        for line, content in ipairs(vim.api.nvim_buf_get_lines(tree_buf, 0, -1, false)) do
            if content:find(name, 1, true) then
                return line
            end
        end
        error("Missing tree row for " .. name)
    end
    local function badges(name)
        vim.cmd.redraw()
        local row = vim.fn.screenpos(tree, row_for(name), 1).row
        local edge = vim.fn.win_screenpos(tree)[2] + vim.api.nvim_win_get_width(tree) - 1
        return vim.fn.screenstring(row, edge - 3), vim.fn.screenstring(row, edge - 1)
    end
    vim.api.nvim_win_set_cursor(tree, { row_for("tracked.txt"), 0 })
    vim.cmd.GitReview("review-base")
    assert(vim.wait(4000, function()
        local ordinary, review = badges("tracked.txt")
        return ordinary == "✗" and review == "✗"
    end), "The ordinary and branch badges did not render side by side")
    assert(vim.deep_equal({ badges("added.txt") }, { "✓", "★" }))
    assert(vim.deep_equal({ badges("scratch.txt") }, { "★", " " }))

    for name, color in pairs({ retired = "Removed", changed = "Changed" }) do
        local row = row_for(name)
        local marks = vim.api.nvim_buf_get_extmarks(tree_buf, -1, { row - 1, 0 }, { row - 1, -1 }, { details = true })
        assert(vim.iter(marks):any(function(mark)
            local text = mark[4].virt_text
            return text and text[1][1] == "Δ" and text[1][2] == color
        end), "Wrong collapsed delta for " .. name)
        vim.api.nvim_win_set_cursor(tree, { row, 0 })
        api.node.open.edit()
        assert(select(2, badges(name)) == " ", "Expanded directory kept its delta")
        if name == "changed" then
            assert(select(2, badges("child.txt")) == "✗")
        end
        api.node.open.edit()
        assert(select(2, badges(name)) == "Δ")
    end

    assert(vim.wait(4000, function()
        vim.cmd.redraw()
        local row = vim.fn.screenpos(editor, 3, 1).row
        local left = vim.fn.win_screenpos(editor)[2]
        return vim.fn.screenstring(row, left) == "┃" and vim.fn.screenstring(row, left + 2) == "~"
    end), "The ordinary and branch gutter signs did not render together")
    vim.api.nvim_win_set_cursor(tree, { row_for("new name.txt"), 0 })
    vim.fn.maparg(",gd", "n", false, true).callback()
    assert(vim.iter(vim.api.nvim_tabpage_list_wins(0)):any(function(win)
        local buf = vim.api.nvim_win_get_buf(win)
        return vim.wo[win].diff and vim.api.nvim_buf_get_name(buf):match("^fugitive://")
            and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == "renamed file"
    end), "Tree diff did not use the original name from the base")
    local tree_git = require("nvim-tree.git")
    local reload = tree_git.reload_all_projects
    tree_git.reload_all_projects = function() error("Review cleanup rescanned Git status") end
    local stopped, err = pcall(vim.cmd.GitReviewOff)
    tree_git.reload_all_projects = reload
    assert(stopped, err)
    local _, last_badge = badges("tracked.txt")
    assert(last_badge == "✗", "Stopping review should leave the ordinary Git badge at the right edge")
end

local cwd = vim.fn.getcwd()
local ok, err = xpcall(run, debug.traceback)
vim.cmd.cd(vim.fn.fnameescape(cwd))
vim.fn.delete(root, "rf")
assert(ok, err)
print("Git review UI: tree badges, folder deltas, simultaneous gutters and renamed-file diff passed")
