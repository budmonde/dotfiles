local M = {}

function M.selected_git_dir(node)
    node = node or require("nvim-tree.api").tree.get_node_under_cursor()
    local path = node and node.absolute_path
    local git_dir = path and vim.fn.FugitiveExtractGitDir(path) or ""
    if git_dir == "" then
        vim.notify("The selected nvim-tree node is not in a Git repository", vim.log.levels.WARN)
        return nil
    end
    return git_dir
end

function M.run_with_git_dir(git_dir, command)
    local buffer = vim.api.nvim_get_current_buf()
    local previous_git_dir = vim.b[buffer].git_dir
    vim.b[buffer].git_dir = git_dir
    local ok, error_message = pcall(vim.cmd, command)
    if vim.api.nvim_buf_is_valid(buffer) then
        vim.b[buffer].git_dir = previous_git_dir
    end
    if not ok then
        vim.notify(error_message, vim.log.levels.ERROR)
    end
end

return M
