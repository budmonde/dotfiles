local M = {}

function M.prepare(window)
    -- Native sessions reopen tree buffer names as ordinary missing files.
    -- Clear those names before nvim-tree's rogue-buffer cleanup sees them.
    local buffer = vim.api.nvim_win_get_buf(window)
    local name = vim.api.nvim_buf_get_name(buffer)
    if vim.fn.fnamemodify(name, ":t"):match("^NvimTree_%d+$")
        and vim.bo[buffer].filetype ~= "NvimTree" and vim.fn.filereadable(name) == 0 then
        vim.api.nvim_buf_set_name(buffer, "")
    end
end

local function snapshot(root)
    local expanded = {}
    local function visit(node)
        if node.open then
            expanded[#expanded + 1] = node.absolute_path
            for _, child in ipairs(node.nodes or {}) do
                visit(child)
            end
        end
    end
    visit(root)
    return { root = root.absolute_path, expanded = expanded }
end

function M.setup()
    local api = require("nvim-tree.api")
    local save_views = vim.g.enable_session == 1 or vim.g.enable_session == true
    api.events.subscribe(api.events.Event.TreeRendered, function(event)
        local root = vim.api.nvim_win_call(event.winnr, function()
            local node = api.tree.get_node_under_cursor()
            while node and node.parent do
                node = node.parent
            end
            return node
        end)
        local path = root and root.absolute_path
        if save_views then
            vim.b[event.bufnr].tree_session = root and snapshot(root) or nil
        end
        vim.b[event.bufnr].tab_title = path and { directory = path } or nil
        vim.t[vim.api.nvim_win_get_tabpage(event.winnr)].tree_tab_root = path
    end)
end

function M.capture(window)
    local buffer = vim.api.nvim_win_get_buf(window)
    local saved = vim.b[buffer].tree_session
    if not saved then
        local title = vim.b[buffer].tab_title
        local root = title and title.directory
        local node = require("nvim-tree.api").tree.get_nodes()
        if node and (not root or node.absolute_path == root) then
            saved = snapshot(node)
        elseif root then
            saved = { root = root, expanded = {} }
        end
    end
    if saved then
        saved.width = vim.api.nvim_win_get_width(window)
    end
    return saved
end

function M.restore(window, saved)
    assert(vim.fn.isdirectory(saved.root) == 1, "tree root no longer exists: " .. saved.root)
    local api = require("nvim-tree.api")
    local win_config = vim.api.nvim_win_get_config(window)
    assert(win_config.relative == "", "tree session requires a split")
    if api.tree.winid() ~= window then
        local tree = api.tree.winid()
        assert(not tree, "another tree is already open in this tab")
        api.tree.open({ path = saved.root, winid = window })
    end
    api.tree.change_root(saved.root)
    local root = api.tree.get_node_under_cursor()
    while root and root.parent do
        root = root.parent
    end
    local expanded = {}
    for _, path in ipairs(saved.expanded) do
        expanded[path] = true
    end
    api.node.expand(root, { expand_until = function(_, node) return expanded[node.absolute_path] == true end })
    vim.api.nvim_win_set_width(window, saved.width)
end

return M
