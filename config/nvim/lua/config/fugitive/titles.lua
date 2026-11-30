local M = {}
local branches = {}

function M.branch(git_dir)
    local directory = vim.fn.FugitiveActualDir(git_dir)
    if directory == "" then
        return nil
    end
    local head = vim.fs.joinpath(directory, "HEAD")
    local stat = vim.uv.fs_stat(head)
    if not stat then
        branches[head] = nil
        return nil
    end
    local cached = branches[head]
    if cached and cached.inode == stat.ino and vim.deep_equal(cached.mtime, stat.mtime)
        and vim.deep_equal(cached.ctime, stat.ctime) then
        return cached.branch
    end
    local ok, lines = pcall(vim.fn.readfile, head, "", 1)
    local branch = ok and lines[1] and lines[1]:match("^ref: refs/heads/(.+)$") or nil
    branches[head] = { inode = stat.ino, mtime = stat.mtime, ctime = stat.ctime, branch = branch }
    return branch
end

function M.for_repository(git_dir, title)
    local directory = vim.fn.FugitiveWorkTree(git_dir)
    return { directory = directory ~= "" and directory or git_dir, title = title, kind = "git", git_dir = git_dir }
end

function M.setup(group)
    vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = { "FugitiveIndex", "FugitiveCommit" },
        callback = function(event)
            local revision = event.match == "FugitiveCommit" and vim.fn.FugitiveParse()[1] or nil
            local title = revision and revision:sub(1, 7) or "status"
            vim.b.tab_title = M.for_repository(vim.fn.FugitiveGitDir(), title)
        end,
    })
    vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "FugitivePager",
        callback = function()
            local result = vim.fn.FugitiveResult(vim.api.nvim_get_current_buf())
            if type(result) == "table" and result.git_dir and result.args then
                vim.b.tab_title = M.for_repository(result.git_dir, result.args[1] or "output")
            end
        end,
    })
    vim.api.nvim_create_autocmd("QuickFixCmdPost", {
        group = group,
        pattern = "cfugitive-log",
        callback = function()
            local context = vim.fn.getqflist({ context = 0 }).context
            context = type(context) == "table" and context or {}
            context.tab_title = M.for_repository(vim.fn.FugitiveGitDir(), "log")
            vim.fn.setqflist({}, "a", { context = context })
        end,
    })
end

return M
