local script_path = debug.getinfo(1, "S").source:sub(2)
local nvim_root = vim.fs.dirname(vim.fs.dirname(script_path))
local fugitive_root = vim.fs.joinpath(vim.fn.stdpath("data"), "lazy", "vim-fugitive")
assert(vim.uv.fs_stat(fugitive_root), "vim-fugitive is not installed at " .. fugitive_root)
vim.opt.runtimepath:prepend(nvim_root)
vim.opt.runtimepath:prepend(fugitive_root)
vim.cmd.runtime("plugin/fugitive.vim")
require("config.fugitive").setup()
local labels = require("config.tab_labels")
labels.setup()
for _, plugin in ipairs({ "lualine.nvim", "nvim-web-devicons", "gruvbox-material" }) do
    vim.opt.runtimepath:prepend(vim.fs.joinpath(vim.fn.stdpath("data"), "lazy", plugin))
end
package.loaded.lazy = {
    setup = function(plugins)
        for _, plugin in ipairs(plugins) do
            if plugin[1] == "nvim-lualine/lualine.nvim" then
                plugin.config()
            end
        end
    end,
}
require("config.lazy")
local lualine = require("lualine")

local root = vim.fn.tempname() .. " project%name"
vim.fn.mkdir(root, "p")
local dirname = vim.fn.fnamemodify(root, ":t")
local function label()
    return vim.api.nvim_eval_statusline(labels.format("fallback", { tabnr = vim.fn.tabpagenr() }), { use_tabline = true }).str
end
local function statusline(active)
    return vim.api.nvim_eval_statusline(lualine.statusline(active), { maxwidth = 300 }).str
end
local function assert_git_statusline()
    for _, active in ipairs({ true, false }) do
        local rendered = statusline(active)
        assert(rendered:find(label(), 1, true), "statusline title differs from tab title: " .. rendered)
        assert(not rendered:find("NORMAL", 1, true), "Git view shows an irrelevant mode indicator")
        assert(not rendered:find("fugitive://", 1, true), "Git view shows its internal buffer name")
        assert(rendered:find(" statusline-branch", 1, true), "Git view lost its branch name: " .. rendered)
        assert(rendered:find("", 1, true), "Git view lost its title's right arrow: " .. rendered)
    end
end
local function git(...)
    local command = { "git", "-C", root }
    vim.list_extend(command, { ... })
    local result = vim.system(command, { text = true }):wait()
    assert(result.code == 0, result.stderr)
    return vim.trim(result.stdout)
end

local ok, err = xpcall(function()
    git("init")
    git("config", "user.name", "Test")
    git("config", "user.email", "test@example.invalid")
    git("config", "commit.gpgsign", "false")
    git("config", "alias.sl", "sl1")
    git("config", "alias.sl1", "log --graph --oneline --all")
    vim.fn.writefile({ "file content" }, root .. "/example.txt")
    git("add", "example.txt")
    git("commit", "-m", "Initial commit")
    git("branch", "-M", "statusline-branch")
    vim.cmd.cd(vim.fn.fnameescape(root))
    assert(label() == dirname, "unnamed buffer should show its directory")
    vim.cmd.edit(vim.fn.fnameescape(root .. "/example.txt"))
    assert(label() == dirname .. "  statusline-branch  example.txt", "file label should include its project branch")
    local head = root .. "/.git/HEAD"
    local second = assert(vim.uv.fs_stat(head)).mtime.sec
    git("branch", "-m", "renamed-branch")
    assert(vim.uv.fs_utime(head, second, second))
    assert(label() == dirname .. "  renamed-branch  example.txt", "branch title is stale after a same-second rename")
    git("branch", "-m", "statusline-branch")
    vim.g.use_nerd_fonts = 0
    assert(label() == dirname .. " git statusline-branch > example.txt", "file label lost its ASCII fallback")
    vim.g.use_nerd_fonts = 1
    vim.fn.mkdir(root .. "/src", "p")
    vim.cmd.edit(vim.fn.fnameescape(root .. "/src/nested.txt"))
    vim.t.tree_tab_root = root
    local tabline = vim.api.nvim_eval_statusline(vim.o.tabline, { use_tabline = true, maxwidth = 300 }).str
    assert(tabline:find(dirname .. "  statusline-branch  nested.txt", 1, true), "tabline did not use the tree root's branch")
    vim.t.tree_tab_root = vim.fs.dirname(root)
    assert(label() == vim.fs.basename(vim.fs.dirname(root)) .. "  nested.txt", "file branch leaked into a non-Git project")
    vim.t.tree_tab_root = nil
    vim.cmd.edit(vim.fn.fnameescape(root .. "/example.txt"))
    assert(statusline(true):find("NORMAL", 1, true), "ordinary files lost their mode indicator")

    vim.cmd.Git()
    assert(label() == dirname .. " 󰊢 status", "status creator did not supply its title")
    assert_git_statusline()
    local git_window = vim.api.nvim_get_current_win()
    vim.cmd.vnew()
    assert(statusline(true):find("NORMAL", 1, true), "file window inherited the Git layout")
    vim.api.nvim_win_call(git_window, assert_git_statusline)
    vim.cmd.close()
    vim.cmd.Git({ args = { "-p sl" } })
    assert(label() == dirname .. " 󰊢 smartlog", "smartlog creator did not supply its title")
    assert_git_statusline()
    vim.cmd.Git({ args = { "++curwin -p sl" } })
    assert(label() == dirname .. " 󰊢 smartlog", "refresh lost the smartlog title")

    assert(labels.render():find("%%#DotfilesGitTabSelected#%%1T"), "selected Git tab lacks its color")
    vim.cmd.Gedit({ args = { "HEAD" } })
    assert(label() == dirname .. " 󰊢 " .. git("rev-parse", "HEAD"):sub(1, 7), "commit title should use its short hash")
    assert_git_statusline()
    vim.cmd.tabnew()
    assert(labels.render():find("%%#DotfilesGitTab#%%1T"), "inactive Git tab lacks its color")
    local rendered = vim.api.nvim_eval_statusline(labels.render(), { use_tabline = true, maxwidth = 300 }).str
    assert(rendered:find(dirname .. " 󰊢 ", 1, true), "rendered tabline lost the Git title")
    assert(not rendered:find("|", 1, true), "tabs should not insert separator characters")
    vim.cmd.tabclose()
    vim.api.nvim_exec_autocmds("ColorScheme", {})
    assert(vim.api.nvim_get_hl(0, { name = "DotfilesGitTabSelected" }).fg, "Git tab color lost on colorscheme change")
    vim.cmd.Gclog({ args = { "--all" } })
    vim.cmd.copen()
    assert(label() == dirname .. " 󰊢 log", "log list did not supply its title")
    assert_git_statusline()
    vim.cmd.cd(vim.fn.fnameescape(vim.fn.fnamemodify(root, ":h")))
    assert(label() == dirname .. " 󰊢 log", "log title followed cwd instead of its repository")
    assert_git_statusline()
    vim.fn.setqflist({}, " ", { title = "Other results", items = {} })
    assert(label() == "fallback", "Git title leaked into a different quickfix list")
    assert(statusline(true):find("NORMAL", 1, true), "Git layout leaked into a different quickfix list")

    vim.cmd("tabnew")
    assert(labels.format("fallback", { tabnr = 1 }) == "fallback", "quickfix Git title survived list replacement")
    vim.bo.filetype = "NvimTree"
    vim.bo.buftype = "nofile"
    vim.b.tab_title = { directory = root }
    assert(label() == dirname .. "  statusline-branch", "tree label should include its root's branch")
    vim.b.tab_title = { directory = "/" }
    assert(label() == "/", "filesystem root label incorrect")
    vim.cmd.tabprevious()
    assert(labels.format("fallback", { tabnr = 2 }) == "/", "inactive tab used the active buffer")
end, debug.traceback)

vim.cmd("silent! tabonly!")
vim.cmd("silent! only!")
vim.cmd.enew()
vim.cmd.cd("/tmp")
vim.fn.delete(root, "rf")
assert(ok, err)
print("tab labels: files, directories, Git views, refresh, and quickfix reuse passed")
