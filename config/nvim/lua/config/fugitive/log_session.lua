local M = {}

function M.capture()
    local list = vim.fn.getqflist({ title = 0, context = 0, idx = 0 })
    local title = type(list.context) == "table" and list.context.tab_title
    if not title or title.kind ~= "git" or title.title ~= "log" then
        return nil
    end

    list.items = vim.fn.getqflist()
    for _, item in ipairs(list.items) do
        if item.bufnr and item.bufnr > 0 then
            item.filename = vim.api.nvim_buf_get_name(item.bufnr)
        end
        item.bufnr = nil
    end
    return list
end

function M.restore(list)
    assert(vim.fn.setqflist({}, " ", list) == 0, "could not recreate Git log results")
    local current = vim.api.nvim_get_current_win()
    local previous_windows = vim.api.nvim_tabpage_list_wins(0)
    local layout = vim.fn.winrestcmd()
    vim.cmd.copen()
    local window = vim.api.nvim_get_current_win()
    local buffer = vim.api.nvim_get_current_buf()
    -- Initialize the quickfix buffer without keeping a new split.
    if not vim.tbl_contains(previous_windows, window) then
        vim.api.nvim_win_close(window, true)
        vim.cmd(layout)
    end
    vim.api.nvim_set_current_win(current)
    return buffer
end

return M
