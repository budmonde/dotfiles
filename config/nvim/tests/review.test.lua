local nvim_root = vim.fs.dirname(vim.fs.dirname(debug.getinfo(1, "S").source:sub(2)))
vim.opt.runtimepath:prepend(nvim_root)
vim.opt.runtimepath:prepend(vim.fs.joinpath(vim.fn.stdpath("data"), "lazy", "vim-fugitive"))
vim.cmd.runtime("plugin/fugitive.vim")

local review = require("config.fugitive.review")
review.setup(vim.api.nvim_create_augroup("ReviewTest", { clear = true }))

local function test(fixture)
    local root = vim.fs.joinpath(fixture, "checkout")
    vim.fn.mkdir(root, "p")
    local alias = vim.fs.joinpath(fixture, "alias")
    assert(vim.uv.fs_symlink(root, alias, { junction = vim.fn.has("win32") == 1, dir = true }))
    local function git(...)
        local args = { "git", "-C", root, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.com", "-c", "commit.gpgsign=false" }
        local result = vim.system(vim.list_extend(args, { ... }), { text = true }):wait()
        assert(result.code == 0, result.stderr)
    end
    local function write(name, lines)
        assert(vim.fn.writefile(lines, vim.fs.joinpath(root, name)) == 0)
    end

    git("init", "-q")
    write("tracked file.txt", { "base", "unchanged", "later" })
    vim.fn.mkdir(vim.fs.joinpath(root, "mixed", "nested"), "p")
    vim.fn.mkdir(vim.fs.joinpath(root, "modified"), "p")
    write("mixed/nested/deleted.txt", { "removed contents" })
    write("mixed/a.txt", { "base" })
    write("clean.txt", { "base" })
    write("removed.txt", { "base" })
    write("modified/file.txt", { "base" })
    git("add", ".")
    git("commit", "-qm", "Base")
    git("branch", "review-base")
    write("tracked file.txt", { "branch", "unchanged", "later" })
    git("add", ".")
    git("commit", "-qm", "Layer")
    write("tracked file.txt", { "branch", "unchanged", "working" })
    vim.fn.delete(vim.fs.joinpath(root, "mixed/nested/deleted.txt"))
    write("mixed/a.txt", { "working" })
    write("modified/file.txt", { "working" })

    write("added.txt", { "added", "more added", "last added" })
    git("add", "added.txt")
    write("scratch.txt", { "untracked" })
    git("rm", "--cached", "removed.txt")
    local linked = vim.fs.joinpath(fixture, "linked")
    git("worktree", "add", "--detach", linked, "review-base")
    vim.cmd.edit(vim.fn.fnameescape(vim.fs.joinpath(linked, "mixed/a.txt")))
    local outside = vim.api.nvim_get_current_buf()
    vim.cmd.tabedit(vim.fn.fnameescape(vim.fs.joinpath(root, "mixed/a.txt")))
    local other_tab = vim.api.nvim_get_current_tabpage()
    local other_buffer = vim.api.nvim_get_current_buf()
    vim.cmd.tabedit(vim.fn.fnameescape(vim.fs.joinpath(alias, "tracked file.txt")))
    local review_tab = vim.api.nvim_get_current_tabpage()
    local buffer = vim.api.nvim_get_current_buf()
    vim.cmd.GitReview("review-base")
    local namespace = vim.api.nvim_get_namespaces().dotfiles_git_review
    local function marks(buf)
        return vim.api.nvim_buf_get_extmarks(buf or buffer, namespace, 0, -1, { details = true })
    end
    assert(vim.wait(4000, function() return #marks() == 2 end), "Missing branch and working tree hunks")
    assert(review.marker(vim.fs.joinpath(root, "tracked file.txt")) == "M")
    assert(review.marker(vim.fs.joinpath(root, "mixed/nested/deleted.txt")) == "D")
    for _, path in ipairs({ "mixed", "mixed/nested", "modified" }) do
        local marker, _, deleted = review.marker(vim.fs.joinpath(root, path))
        assert(marker == "Δ" and deleted == (path ~= "modified"), "Incorrect deletion summary for " .. path)
    end
    assert(review.marker(vim.fn.tempname()) == nil, "Review leaked outside the checkout")

    assert(review.marker(vim.fs.joinpath(alias, "tracked file.txt")) == "M")
    assert(review.marker(vim.fs.joinpath(linked, "mixed/a.txt")) == nil)
    assert(not vim.b[outside].dotfiles_git_review)
    vim.api.nvim_set_current_tabpage(other_tab)
    assert(vim.wait(3000, function() return #marks(other_buffer) == 1 end))
    assert(vim.b[other_buffer].dotfiles_git_review == "review-base → working tree")
    vim.api.nvim_set_current_tabpage(review_tab)
    local file_win = vim.api.nvim_get_current_win()
    review.diff_file()
    local function close_baseline()
        local windows = vim.api.nvim_tabpage_list_wins(review_tab)
        assert(#windows == 2 and vim.api.nvim_get_current_win() == file_win)
        local baseline = windows[1] == file_win and windows[2] or windows[1]
        assert(vim.wo[baseline].diff and vim.wo[file_win].diff)
        local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(baseline), 0, -1, false)
        vim.api.nvim_win_close(baseline, false)
        return lines
    end
    assert(close_baseline()[1] == "base", "Symlinked checkout silently diffed against HEAD")

    vim.api.nvim_buf_set_lines(buffer, -1, -1, false, { "unsaved" })
    vim.api.nvim_exec_autocmds("TextChanged", { buffer = buffer })
    assert(vim.wait(3000, function() return #marks() == 3 end), "Missing unsaved addition")
    vim.cmd.write()
    vim.cmd.edit(vim.fs.joinpath(root, "added.txt"))
    assert(vim.wait(3000, function() return #marks(0) == 1 end))
    assert(marks(0)[1][4].end_row == 2, "Expected one sign range over all added lines")
    vim.v.errmsg = ""
    review.diff_file()
    assert(vim.deep_equal(close_baseline(), { "" }) and vim.v.errmsg == "")
    assert(not vim.api.nvim_exec2("messages", { output = true }).output:find("fatal:", 1, true))

    -- A tracked file can have only unsaved edits. The same edit on an untracked file is excluded.
    for _, name in ipairs({ "clean.txt", "removed.txt", "scratch.txt" }) do
        vim.cmd.edit(vim.fs.joinpath(root, name))
        vim.api.nvim_buf_set_lines(0, 0, 1, false, { "edited" })
        vim.api.nvim_exec_autocmds("TextChangedI", { buffer = 0 })
        if name == "clean.txt" then
            assert(vim.wait(3000, function() return #marks(0) == 1 end))
        else
            assert(not vim.wait(200, function() return #marks(0) > 0 end), "Untracked edit acquired review signs")
        end
        vim.cmd.write()
    end
    review.diff_file()
    assert(#vim.api.nvim_tabpage_list_wins(review_tab) == 1, "Untracked file opened a review diff")
    assert(#marks(0) == 0)
    vim.cmd.GitReviewFiles()
    local patch = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert(patch:find("-removed contents", 1, true), "Full review omitted deletion")

    vim.cmd.GitReviewOff()
    assert(not next(marks()), "Review signs survived reset")
    assert(review.marker(vim.fs.joinpath(root, "tracked file.txt")) == nil)
    assert(vim.b[buffer].dotfiles_git_review == nil and not vim.b[other_buffer].dotfiles_git_review)
end

local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local ok, err = xpcall(function() test(root) end, debug.traceback)
vim.cmd("silent! %bwipeout!")
vim.fn.delete(root, "rf")
assert(ok, err)
print("Git review: worktree identity, tabs, tracked and unsaved hunks, additions, deletion and reset passed")
