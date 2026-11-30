local M = {}

function M.setup()
    local function highlights()
        local colors = vim.o.background == "light" and {
            DotfilesTab = { fg = "#3c3836", bg = "#e5ddcf" },
            DotfilesTabSelected = { fg = "#fffaf3", bg = "#5b4d3c", bold = true },
            DotfilesGitTab = { fg = "#23384a", bg = "#d8e5ef" },
            DotfilesGitTabSelected = { fg = "#fffaf3", bg = "#2d5373", bold = true },
        } or {
            DotfilesTab = { fg = "#ebdbb2", bg = "#3c3836" },
            DotfilesTabSelected = { fg = "#282828", bg = "#d4be98", bold = true },
            DotfilesGitTab = { fg = "#e6edf3", bg = "#31465d" },
            DotfilesGitTabSelected = { fg = "#182330", bg = "#a9c7e8", bold = true },
        }
        for group, color in pairs(colors) do
            vim.api.nvim_set_hl(0, group, color)
        end
    end
    vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("DotfilesTabLabels", { clear = true }),
        callback = highlights,
    })
    highlights()
    vim.o.tabline = "%!v:lua.require'config.tab_labels'.render()"
    vim.o.showtabline = 2
end

function M.view_title(window)
    local buffer = vim.api.nvim_win_get_buf(window)
    local title = vim.b[buffer].tab_title
    if vim.bo[buffer].buftype == "quickfix" then
        local info = vim.fn.getwininfo(window)[1]
        local list = info.loclist == 1 and vim.fn.getloclist(window, { context = 0 })
            or vim.fn.getqflist({ context = 0 })
        title = type(list.context) == "table" and list.context.tab_title or nil
    end
    return title
end

local function project_branch(directory)
    if vim.fn.exists("*FugitiveExtractGitDir") == 0 then
        return nil
    end
    -- A trailing slash tells Fugitive to start its search in this directory.
    local git_dir = vim.fn.FugitiveExtractGitDir(directory:gsub("/$", "") .. "/")
    if git_dir ~= "" then
        return require("config.fugitive.titles").branch(git_dir)
    end
end

function M.format_title(title)
    local dirname = vim.fn.fnamemodify(title.directory, ":t")
    if dirname == "" then
        dirname = title.directory
    end
    local nerd_fonts = vim.g.use_nerd_fonts ~= 0
    local branch_separator = nerd_fonts and "  " or " git "
    if title.branch then
        dirname = dirname .. branch_separator .. title.branch
    end
    local separator = title.kind == "git" and (nerd_fonts and " 󰊢 " or " git ")
        or (nerd_fonts and "  " or " > ")
    return (dirname .. (title.title and separator .. title.title or "")):gsub("%%", "%%%%")
end

function M.format(name, context)
    local window = vim.api.nvim_tabpage_get_win(vim.api.nvim_list_tabpages()[context.tabnr])
    local buffer = vim.api.nvim_win_get_buf(window)
    local tree_root = vim.t[vim.api.nvim_win_get_tabpage(window)].tree_tab_root
    local title = M.view_title(window)

    local directory, filename
    if title then
        directory, filename = title.directory, title.title
    elseif vim.bo[buffer].buftype == "" then
        local path = vim.api.nvim_buf_get_name(buffer)
        if path ~= "" then
            directory, filename = tree_root or vim.fn.fnamemodify(path, ":h"), vim.fn.fnamemodify(path, ":t")
        else
            directory = tree_root or vim.fn.getcwd(window)
        end
    end
    if not directory or directory == "" then
        return name
    end
    local kind = title and title.kind
    local show_branch = (not title and filename) or vim.bo[buffer].filetype == "NvimTree"
    local branch = show_branch and project_branch(directory) or nil
    return M.format_title({ directory = directory, title = filename, kind = kind, branch = branch }), kind
end

function M.render()
    local tabs = {}
    for number, tab in ipairs(vim.api.nvim_list_tabpages()) do
        local selected = number == vim.fn.tabpagenr()
        local buffer = vim.api.nvim_win_get_buf(vim.api.nvim_tabpage_get_win(tab))
        local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buffer), ":t")
        name = name ~= "" and name:gsub("%%", "%%%%") or "[No Name]"
        local modified = false
        for _, tab_buffer in ipairs(vim.fn.tabpagebuflist(number)) do
            modified = modified or vim.bo[tab_buffer].modified
        end
        local label, kind = M.format(name, { tabnr = number })
        local highlight = kind == "git" and "DotfilesGitTab" or "DotfilesTab"
        highlight = highlight .. (selected and "Selected" or "")
        tabs[#tabs + 1] = (selected and "%<" or "") .. "%#" .. highlight .. "#"
            .. "%" .. number .. "T " .. number .. (modified and "+ " or " ")
            .. label .. " %T%#TabLineFill#"
    end
    return table.concat(tabs)
end

return M
