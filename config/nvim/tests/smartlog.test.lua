local script_path = debug.getinfo(1, "S").source:sub(2)
local nvim_root = vim.fs.dirname(vim.fs.dirname(script_path))
local fugitive_root = vim.fs.joinpath(vim.fn.stdpath("data"), "lazy", "vim-fugitive")

assert(vim.uv.fs_stat(fugitive_root), "vim-fugitive is not installed at " .. fugitive_root)
vim.opt.runtimepath:prepend(nvim_root)
vim.opt.runtimepath:prepend(fugitive_root)
vim.cmd.runtime("plugin/fugitive.vim")
require("config.fugitive").setup()

local root = vim.fn.tempname() .. " smartlog"
vim.fn.mkdir(root, "p")

local function git(...)
    local command = { "git", "-C", root }
    vim.list_extend(command, { ... })
    local result = vim.system(command, { text = true }):wait()
    assert(result.code == 0, result.stderr)
    return vim.trim(result.stdout)
end

local function lines()
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

local function refresh()
    local mapping = vim.fn.maparg("R", "n", false, true)
    assert(mapping.buffer == 1 and mapping.desc == "Refresh Git smartlog")
    mapping.callback()
end

local ok, err = xpcall(function()
    git("init")
    git("config", "user.name", "Test")
    git("config", "user.email", "test@example.invalid")
    git("config", "commit.gpgsign", "false")
    git("config", "alias.sl", "sl1")
    git("config", "alias.sl1", "log --graph --oneline --all")
    git("commit", "--allow-empty", "-m", "Initial smartlog commit")

    vim.b.git_dir = vim.fs.joinpath(root, ".git")
    vim.cmd.Git({ args = { "-p sl --grep='smartlog commit'" } })
    assert(vim.fn.maparg("R", "n") == "", "smartlog chose a key without main configuration")

    package.loaded.lazy = {
        setup = function(plugins)
            for _, plugin in ipairs(plugins) do
                if plugin[1] == "tpope/vim-fugitive" then
                    plugin.config()
                    return
                end
            end
            error("Fugitive plugin configuration was not found")
        end,
    }
    require("config.lazy")
    vim.cmd.Git({ args = { "++curwin -p sl --grep='smartlog commit'" } })
    assert(lines():find("Initial smartlog commit", 1, true))
    local window = vim.api.nvim_get_current_win()
    local window_count = #vim.api.nvim_list_wins()

    git("commit", "--allow-empty", "-m", "Updated smartlog commit")
    git("commit", "--allow-empty", "-m", "Excluded commit")
    assert(not lines():find("Updated smartlog commit", 1, true))
    vim.cmd.cd(vim.fn.fnameescape(vim.fn.fnamemodify(root, ":h")))
    refresh()
    assert(lines():find("Updated smartlog commit", 1, true))
    assert(not lines():find("Excluded commit", 1, true), "refresh lost the log filter")
    assert(vim.fn.FugitiveResult(vim.api.nvim_get_current_buf()).git_dir == vim.fs.joinpath(root, ".git"))
    assert(vim.api.nvim_get_current_win() == window)
    assert(#vim.api.nvim_list_wins() == window_count, "refresh opened another window")
    assert(vim.bo.modifiable == false)
    assert(vim.fn.hlexists("FugitiveSmartlogHash") == 1)
    refresh()
    assert(lines():find("Updated smartlog commit", 1, true))

    vim.cmd.enew()
    assert(vim.fn.maparg("R", "n") == "", "refresh mapping leaked into a normal buffer")
end, debug.traceback)

vim.fn.delete(root, "rf")
assert(ok, err)
print("smartlog: refresh integration passed")
