local SubmoduleDecorator = require("nvim-tree.api").Decorator:extend()
local manifests = {}

local function set_highlight()
    vim.api.nvim_set_hl(0, "NvimTreeSubmoduleIcon", { fg = "#61afef", ctermfg = 75, bold = true })
end

set_highlight()
vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("DotfilesSubmoduleIcons", { clear = true }),
    callback = set_highlight,
})

local function read_submodules(path, stat)
    local cached = manifests[path]
    local stamp = table.concat({ stat.mtime.sec, stat.mtime.nsec, stat.size }, ":")
    if cached and cached.stamp == stamp then
        return cached.paths
    end

    -- Read declarations rather than status, including uninitialized submodules.
    local result = vim.system({
        "git", "config", "--file", path, "--null", "--get-regexp", "^submodule\\..*\\.path$",
    }, { text = false }):wait(1000)
    local paths = {}
    if result.code == 0 then
        local root = vim.fs.dirname(path)
        for entry in result.stdout:gmatch("[^%z]+") do
            local relative = entry:match("^[^\n]+\n(.*)$")
            if relative then
                paths[vim.fs.normalize(vim.fs.joinpath(root, relative))] = true
            end
        end
    end
    manifests[path] = { stamp = stamp, paths = paths }
    return paths
end

function SubmoduleDecorator:new()
    self.enabled = true
    self.highlight_range = "none"
    self.icon_placement = "none"
    self.directories = {}
    self.submodule_icon = {
        str = vim.g.use_nerd_fonts ~= 0 and "" or "[S]",
        hl = { "NvimTreeSubmoduleIcon" },
    }
end

-- Resolve each ancestor at most once per render; reread changed manifests only.
function SubmoduleDecorator:submodules_for(directory)
    if self.directories[directory] then
        return self.directories[directory]
    end
    local path = vim.fs.joinpath(directory, ".gitmodules")
    local stat = vim.uv.fs_stat(path)
    local paths
    if stat and stat.type == "file" then
        paths = read_submodules(path, stat)
    else
        local parent = vim.fs.dirname(directory)
        paths = parent and parent ~= directory and self:submodules_for(parent) or {}
    end
    self.directories[directory] = paths
    return paths
end

function SubmoduleDecorator:icon_node(node)
    if node.type == "directory" then
        local parent = vim.fs.dirname(node.absolute_path)
        if parent and self:submodules_for(parent)[vim.fs.normalize(node.absolute_path)] then
            return self.submodule_icon
        end
    end
end

return SubmoduleDecorator
