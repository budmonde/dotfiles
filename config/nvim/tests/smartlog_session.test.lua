local script = debug.getinfo(1, "S").source:sub(2)
local worker = vim.fs.joinpath(vim.fs.dirname(script), "support", "smartlog_session.lua")
local root = vim.fn.tempname() .. " session"
vim.fn.mkdir(root, "p")
local function git(repo, ...)
    local command = { "git", "-C", repo }
    vim.list_extend(command, { ... })
    local result = vim.system(command, { text = true }):wait()
    assert(result.code == 0, result.stderr)
end
local function run(stage, state)
    local result = vim.system({ vim.v.progpath, "--headless", "-i", "NONE", "-u", "NONE", "-l", worker }, {
        cwd = root .. "/first",
        env = { XDG_STATE_HOME = root .. "/" .. state, SMARTLOG_SESSION_FIXTURE = root, SMARTLOG_SESSION_STAGE = stage },
        text = true,
        timeout = 10000,
    }):wait()
    assert(result.code == 0, stage .. ": " .. result.stderr .. result.stdout)
end
local ok, err = xpcall(function()
    for _, name in ipairs({ "first", "second" }) do
        local repo = root .. "/" .. name
        vim.fn.mkdir(repo, "p")
        vim.fn.mkdir(repo .. "/nested/deeper", "p")
        vim.fn.writefile({ "nested file" }, repo .. "/nested/deeper/child.txt")
        git(repo, "init")
        git(repo, "config", "user.name", "Test")
        git(repo, "config", "user.email", "test@example.invalid")
        git(repo, "config", "commit.gpgsign", "false")
        git(repo, "config", "alias.sl", "sl1")
        git(repo, "config", "alias.sl1", "log --graph --oneline --all")
        vim.fn.writefile({ "original file" }, repo .. "/original.txt")
        git(repo, "add", "original.txt")
        git(repo, "commit", "-m", "Initial smartlog commit")
        git(repo, "commit", "--allow-empty", "-m", "Second smartlog commit")
        git(repo, "branch", "-M", "session-" .. name)
    end
    run("save", "mixed-state")
    run("save-only", "only-state")
    run("save-logs", "logs-state")
    run("save-trees", "trees-state")
    run("save-trees-only", "tree-only-state")
    run("save", "legacy-state")
    local session_file = vim.fn.glob(root .. "/mixed-state/nvim/sessions/*.vim")
    local session_data = vim.fn.readfile(session_file, "b")
    local sidecar_data = vim.fn.readfile(session_file .. ".smartlogs.json", "b")
    run("quit-empty", "mixed-state")
    assert(vim.deep_equal(session_data, vim.fn.readfile(session_file, "b")), "empty exit overwrote the native session")
    assert(vim.deep_equal(sidecar_data, vim.fn.readfile(session_file .. ".smartlogs.json", "b")), "empty exit removed special views")
    for _, name in ipairs({ "first", "second" }) do
        git(root .. "/" .. name, "commit", "--allow-empty", "-m", "Updated smartlog commit")
        git(root .. "/" .. name, "commit", "--allow-empty", "-m", "Excluded commit")
    end
    run("restore", "mixed-state")
    run("restore-only", "only-state")
    run("restore-logs", "logs-state")
    run("restore-trees", "trees-state")
    run("restore-trees-only", "tree-only-state")
    run("select-legacy", "legacy-state")
    run("occupied-tree", "trees-state")
    run("stale-tree", "trees-state")
end, debug.traceback)
vim.fn.delete(root, "rf")
assert(ok, err)
print("Editor sessions: restart, smartlogs, commit logs/preview, tree panes/roots/expansion/widths, layout, cursor, and view-only saves passed")
