local labels = require("config.tab_labels")
local M = {}

local function git_title()
    local title = labels.view_title(vim.api.nvim_get_current_win())
    return title and title.kind == "git" and title or nil
end

function M.sections(defaults, active)
    local sections = vim.deepcopy(defaults)
    for _, components in pairs(sections) do
        for index, component in ipairs(components) do
            local options = type(component) == "string" and { component } or component
            if options[1] ~= "progress" and options[1] ~= "location" then
                local condition = options.cond
                options.cond = function()
                    return not git_title() and (not condition or condition())
                end
            end
            components[index] = options
        end
    end
    table.insert(sections.lualine_a, 1, {
        function() return labels.format_title(git_title()) end,
        cond = function() return git_title() ~= nil end,
        color = function() return active and "DotfilesGitTabSelected" or "DotfilesGitTab" end,
    })
    table.insert(sections.lualine_b, 1, {
        function()
            local title = git_title()
            local git_dir = title.git_dir or vim.fn.FugitiveExtractGitDir(title.directory)
            local branch = git_dir ~= "" and require("config.fugitive.titles").branch(git_dir)
            if not branch then
                return ""
            end
            local icon = vim.g.use_nerd_fonts ~= 0 and " " or ""
            return (icon .. branch):gsub("%%", "%%%%")
        end,
        cond = function() return git_title() ~= nil end,
    })
    return sections
end

return M
