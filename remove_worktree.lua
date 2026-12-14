-- Worktree removal for rex-projects.
local M = {}

-- Keep dependencies on the project's internal helpers together.
local internal = require("projects")._internal or {}
local project_rows = internal.project_rows
local worktrees = internal.worktrees
local load_state = internal.load_state
local save_state = internal.save_state

-- Older Rex servers and other versions of projects may lack these helpers.
local has_picker, pick = pcall(function() return rex.ui.pick end)
if not has_picker or type(pick) ~= "function"
    or type(project_rows) ~= "function" or type(worktrees) ~= "function"
    or type(load_state) ~= "function" or type(save_state) ~= "function" then
  return M
end

local function message(title, reason, hint)
  pick{ title = title, items = { { id = "ok", title = reason, subtitle = hint } } }
end

local function display_path(project, path)
  local prefix = project .. "/"
  if path:sub(1, #prefix) == prefix then return "./" .. path:sub(#prefix + 1) end
  return internal.short and internal.short(path) or path
end

local function choose_worktree()
  local projects = project_rows()
  -- project_rows appends the "Add project…" action after the folders.
  if #projects > 0 and projects[#projects].id == "\0add" then table.remove(projects) end
  if #projects == 0 then
    message("Remove worktree", "No projects available")
    return
  end
  local project = pick{ title = "Remove worktree", placeholder = "Choose a project", items = projects }
  if not project then return end

  local trees = worktrees(project)
  if not trees or #trees < 2 then
    message("Remove worktree", trees and "No linked worktrees" or "Cannot list worktrees")
    return
  end
  local rows = {}
  for i = 2, #trees do
    local tree = trees[i]
    rows[#rows + 1] = { id = tree.path, title = tree.branch or "Detached HEAD", subtitle = display_path(project, tree.path) }
  end
  local path = pick{ title = "Remove worktree", placeholder = "Choose a worktree", items = rows }
  if path then return project, path end
end

---@alias ExecOptions { cwd?: string, timeout?: number }
---@alias ExecResult { ok: boolean, code: integer, stdout: string, stderr: string }
---@type fun(argv: string[], opts?: ExecOptions): ExecResult?, string?
local exec = rex.exec

local function git(dir, ...)
  local r = exec({ "git", "-C", dir, ... })
  if r and r.ok then return (r.stdout:gsub("[\r\n]+$", "")) end
  return nil, r and r.code
end

local remotes = { "origin", "upstream" }

local function default_refs(project, branch)
  if branch == "main" or branch == "master" then return nil, "Protected branch" end
  local refs = {}
  for _, remote in ipairs(remotes) do
    local ref, code = git(project, "symbolic-ref", "-q", "refs/remotes/" .. remote .. "/HEAD")
    if ref then
      local prefix = "refs/remotes/" .. remote .. "/"
      if ref:sub(1, #prefix) ~= prefix then return nil, "Cannot verify default branch" end
      if ref == prefix .. branch then return nil, "Protected branch" end
      refs[#refs + 1] = ref
    elseif code ~= 1 then
      return nil, "Cannot verify default branch"
    end
  end
  if #refs == 0 then refs = { "refs/heads/main", "refs/heads/master" } end
  return refs
end

local function merged_into(project, head, refs)
  for _, ref in ipairs(refs) do
    if git(project, "merge-base", "--is-ancestor", head, ref) then
      return "Merged into " .. ref:gsub("^refs/remotes/", ""):gsub("^refs/heads/", "")
    end
  end
end

local function github_repo(url)
  if not url then return end
  url = url:lower()
  local slug = url:match("^https://github%.com/(.+)$")
    or url:match("^git@github%.com:(.+)$")
    or url:match("^ssh://git@github%.com/(.+)$")
  if slug then
    slug = slug:gsub("/$", ""):gsub("%.git$", "")
    return slug:match("^[%w%-]+/[%w%._%-]+$")
  end
end

local function merged_pr(project, tree)
  local repos = {}
  for _, remote in ipairs(remotes) do
    local slug = github_repo(git(project, "remote", "get-url", remote))
    if slug then repos[slug] = true end
  end
  if not next(repos) then return nil, "Merge not confirmed", "No GitHub origin or upstream" end

  local failed
  for repo in pairs(repos) do
    local r = exec({
      "gh", "pr", "list", "--repo", "github.com/" .. repo, "--state", "merged",
      "--head", tree.branch, "--json", "number,state,headRefName,headRefOid,headRepository",
    }, { cwd = project, timeout = 30 })
    local ok, prs = pcall(rex.json.decode, r and r.ok and r.stdout or "")
    if not ok or type(prs) ~= "table" then
      failed = true
    else
      for _, pr in ipairs(prs) do
        local head = type(pr) == "table" and pr.headRepository
        local source = type(head) == "table" and head.nameWithOwner
        if type(source) ~= "string" or type(pr.number) ~= "number" then
          failed = true
        elseif repos[source:lower()] and pr.state == "MERGED"
            and pr.headRefName == tree.branch and pr.headRefOid == tree.head then
          return "Merged in " .. repo .. "#" .. pr.number
        end
      end
    end
  end
  if failed then return nil, "Cannot check merged PRs", "Check GitHub CLI access" end
  return nil, "Merge not confirmed", "No matching merged PR for this commit"
end

-- Read the current list again: the checkout may have changed while the picker was open.
local function assess(project, path)
  local trees = worktrees(project)
  if not trees then return nil, "Cannot list worktrees" end
  local tree
  for i, candidate in ipairs(trees) do
    if candidate.path == path then
      if i == 1 then return nil, "Main worktree" end
      tree = candidate
      break
    end
  end
  if not tree or tree.prunable then return nil, "Worktree is missing" end
  if tree.locked then return nil, "Worktree is locked" end
  if not tree.branch then return nil, "Detached HEAD" end
  if not tree.head then return nil, "Cannot determine HEAD" end

  local status = git(path, "status", "--porcelain", "--untracked-files=normal", "--ignore-submodules=none")
  if not status then return nil, "Cannot check worktree status" end
  if status ~= "" then
    return nil, status:sub(1, 2) == "??" and "Untracked files" or "Uncommitted changes"
  end

  local refs, err = default_refs(project, tree.branch)
  if not refs then return nil, err end
  for _, other in ipairs(trees) do
    if other ~= tree and other.branch == tree.branch then return nil, "Branch in use elsewhere" end
  end
  local proof = merged_into(project, tree.head, refs)
  if proof then return tree, proof end
  local pr, reason, hint = merged_pr(project, tree)
  if pr then return tree, pr end
  return nil, reason, hint
end

local function confirm(project, tree, proof)
  local choice = pick{
    title = "Remove " .. tree.branch .. "?",
    placeholder = display_path(project, tree.path),
    items = {
      {
        id = "keep", title = "Keep worktree", detail = proof,
        subtitle = "Usage not checked. Save and stop jobs.",
      },
      {
        id = "remove", title = "Delete folder and local branch",
        subtitle = "Ignored files like .env may be lost.",
      },
    },
  }
  return choice == "remove"
end

-- update-ref checks the expected commit under the ref lock, but unlike
-- branch -d it does not check other worktrees or perform a merge test.
local function delete_branch(project, tree)
  local trees = worktrees(project)
  if not trees or not trees[1] then return "Cannot check other worktrees" end
  for _, other in ipairs(trees) do
    if other.branch == tree.branch then return "Branch in use elsewhere" end
  end
  local refs, err = default_refs(project, tree.branch)
  if not refs then return err end
  local ref = "refs/heads/" .. tree.branch
  if not git(project, "update-ref", "--no-deref", "-d", ref, tree.head) then
    return "Branch changed or Git refused deletion"
  end
end

local function remove_worktree(project, tree)
  local current, reason, hint = assess(project, tree.path)
  if not current then return message("Cannot remove worktree", reason, hint) end
  if current.branch ~= tree.branch or current.head ~= tree.head then
    return message("Cannot remove worktree", "The checkout changed", "Choose the worktree again")
  end

  local r, err = exec({ "git", "-C", project, "worktree", "remove", tree.path })
  if not r or not r.ok then
    local detail = r and r.stderr:match("[^\r\n]+") or err
    return message("Cannot remove worktree", "Git refused removal", detail)
  end

  local state = load_state()
  if state.last[project] == tree.path then
    state.last[project] = nil
    save_state()
  end
  local failure = delete_branch(project, tree)
  if failure then message("Worktree removed", "Branch not deleted: " .. tree.branch, failure) end
end

local function run(ctx)
  if ctx ~= nil and ctx.server ~= nil then
    error("remove_worktree: the session is on " .. ctx.server .. ", and the projects are here", 0)
  end
  local project, path = choose_worktree()
  if not project then return end
  local tree, reason, hint = assess(project, path)
  if not tree then return message("Cannot remove worktree", reason, hint) end
  if confirm(project, tree, reason) then remove_worktree(project, tree) end
end

rex.action{
  name = "remove_worktree",
  title = "Remove Worktree…",
  description = "Delete a merged worktree and its local branch",
  category = "Projects",
  keywords = "delete worktree cleanup",
  run = run,
}

return M
