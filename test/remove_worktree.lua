-- Run with luajit test/remove_worktree.lua, or from remove_worktree_host.lua.
-- Only the command runner and JSON codec differ between the two environments.
local function suite(root, exec, json)
  local function run(...)
    local r = exec({ ... })
    assert(r and r.ok, r and r.stderr or "command failed")
    return (r.stdout:gsub("[\r\n]+$", ""))
  end

  local dir = run("mktemp", "-d")
  assert(dir ~= "" and dir ~= "/")
  local repo = dir .. "/repo"
  local function git(path, ...) return run("git", "-C", path, ...) end
  local function commit(path)
    git(path, "-c", "user.name=test", "-c", "user.email=test@example.org",
      "commit", "--allow-empty", "-qm", "test")
  end

  local original, loaded = rex, package.loaded.projects
  local function test()
    run("git", "init", "-qb", "main", repo)
    commit(repo)
    git(repo, "worktree", "add", "-qb", "feat/x", repo .. "/work tree")
    local wt, action, choice, change, notice, proof
    local select_main, lock_before_removal, after_removal
    local prs, fail, queries, removals, saves = {}, false, 0, 0, 0
    local state, project_picks, checkout_picks, target_picks
    local vanish, dismiss

    local function pick(spec)
      if spec.placeholder == "Choose a project" then
        project_picks = project_picks + 1
        assert(project_picks == 1 and spec.title == "New session")
        return repo
      elseif spec.placeholder == "Choose where to work" then
        checkout_picks = checkout_picks + 1
        assert(checkout_picks <= 2)
        if checkout_picks == 2 then return nil, "timeout" end
        if vanish then git(repo, "worktree", "remove", wt) end
        local last = spec.items[#spec.items]
        assert(last.title == "Remove worktree…" and last.subtitle == "Delete folder and local branch")
        return last.id
      elseif spec.placeholder == "Choose a worktree" then
        target_picks = target_picks + 1
        assert(target_picks <= 2)
        if target_picks == 2 then return nil, "cancelled" end
        assert(#spec.items == 1 and spec.items[1].id == wt)
        assert(spec.items[1].subtitle == "./work tree")
        return select_main and repo or wt
      elseif spec.items[1].id == "keep" then
        assert(spec.title:find("feat/x", 1, true))
        assert(spec.items[1].id == "keep" and spec.items[2].id == "remove")
        assert(spec.items[2].subtitle:find(".env", 1, true))
        assert(spec.items[2].title == "Delete folder and local branch")
        assert(spec.placeholder == "./work tree")
        proof = spec.items[1].detail
        if change then change() end
        if choice == "esc" then return nil, "cancelled" end
        if choice == "timeout" then return nil, "timeout" end
        return choice
      end
      assert(spec.items[1].id == "ok" and notice == nil)
      notice = spec.items[1].title .. " " .. (spec.items[1].subtitle or "")
      if dismiss then return nil, "cancelled" end
      return "ok"
    end

    local function command(argv, opts)
      if argv[1] == "gh" then
        queries = queries + 1
        assert(opts.cwd == repo and argv[5] == "github.com/example/app")
        assert(argv[7] == "merged" and argv[9] == "feat/x")
        if fail then return nil, "gh unavailable" end
        return { ok = true, stdout = json.encode(prs) }
      end
      if argv[4] == "worktree" and argv[5] == "remove" then
        assert(argv[3] == repo and argv[6] == wt and #argv == 6)
        removals = removals + 1
        if lock_before_removal then git(repo, "worktree", "lock", wt) end
        local result = exec(argv)
        if result.ok and after_removal then after_removal() end
        return result
      end
      return exec(argv)
    end

    rex = {
      exec = command, json = json, ui = { pick = pick }, bind = function() end,
      log = function() end,
      call = function() error("Removal must not start a session") end,
      action = function(spec)
        assert(spec.name ~= "remove_worktree", "Unexpected standalone action")
        if spec.name == "new_project_session" then action = spec end
      end,
    }
    local projects = dofile(root .. "/projects.lua")
    package.loaded.projects = projects
    local helpers = projects._internal
    -- Git resolves symlinks in the temporary path for both checkouts.
    local trees = helpers.worktrees(repo)
    repo, wt = trees[1].path, trees[2].path
    projects.setup{ state_file = dir .. "/state.json" }
    state = helpers.load_state()
    state.projects[1] = repo
    state.last[repo], state.last.other = wt, "untouched"
    local rows = helpers.checkout_rows(repo)
    assert(#rows == 3 and rows[1].id == wt, "No removal without the module")
    helpers.save_state = function() saves = saves + 1 end
    dofile(root .. "/remove_worktree.lua")
    rows = helpers.checkout_rows(repo)
    assert(#rows == 4 and rows[1].id == wt and rows[4].title == "Remove worktree…")
    assert(#helpers.checkout_rows(dir) == 1, "Plain folders have no removal option")
    project_picks = 0
    local ok, err = pcall(action.run, { server = "remote" })
    assert(not ok and tostring(err):find("remote") and project_picks == 0)

    local function attempt(answer, during)
      choice, change, notice, proof, queries = answer, during, nil, nil, 0
      project_picks, checkout_picks, target_picks = 0, 0, 0
      action.run({})
      assert(project_picks == 1)
      assert(state.projects[1] == repo and state.last.other == "untouched")
    end

    local function blocked(reason, during)
      local before = removals
      attempt("remove", during)
      assert(notice and notice:find(reason, 1, true), reason .. ": " .. tostring(notice))
      assert(removals == before and saves == 0 and state.last[repo] == wt)
      assert(#helpers.worktrees(repo) == 2)
    end

    attempt("timeout")
    assert(target_picks == 1 and checkout_picks == 1)
    attempt(nil)
    assert(target_picks == 1 and checkout_picks == 1)
    attempt("esc")
    assert(target_picks == 2 and checkout_picks == 2)
    assert(proof == "Merged into main" and queries == 0)
    attempt("keep")
    assert(target_picks == 2 and checkout_picks == 2)
    vanish = true
    attempt("remove")
    assert(notice:find("No linked worktrees") and checkout_picks == 2 and target_picks == 0)
    vanish = false
    git(repo, "worktree", "add", "-q", wt, "feat/x")
    assert(removals == 0 and saves == 0 and state.last[repo] == wt)

    select_main = true
    blocked("Main worktree")
    assert(target_picks == 2 and checkout_picks == 2)
    select_main = false
    run("mv", wt, wt .. "-moved")
    blocked("missing")
    run("mv", wt .. "-moved", wt)

    -- Git can still refuse removal after the final check.
    lock_before_removal = true
    attempt("remove")
    assert(notice and removals == 1 and saves == 0 and state.last[repo] == wt)
    assert(helpers.worktrees(repo)[2].locked)
    lock_before_removal = false
    git(repo, "worktree", "unlock", wt)
    git(repo, "worktree", "lock", "--reason", "busy", wt)
    dismiss = true
    blocked("locked")
    assert(target_picks == 2 and checkout_picks == 2)
    dismiss = false
    git(repo, "worktree", "unlock", wt)
    git(wt, "branch", "-m", "master")
    blocked("Protected branch")
    git(wt, "branch", "-m", "feat/x")
    git(repo, "update-ref", "refs/remotes/origin/feat/x", git(wt, "rev-parse", "HEAD"))
    git(repo, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/feat/x")
    blocked("Protected branch")
    git(repo, "symbolic-ref", "--delete", "refs/remotes/origin/HEAD")
    git(wt, "checkout", "-q", "--detach")
    blocked("Detached")
    git(wt, "checkout", "-q", "feat/x")
    blocked("checkout changed", function() git(wt, "branch", "-m", "other") end)
    git(wt, "branch", "-m", "feat/x")
    commit(repo)
    blocked("checkout changed", function() git(wt, "merge", "--ff-only", "main") end)

    git(wt, "config", "status.showUntrackedFiles", "no")
    blocked("Untracked", function() run("touch", wt .. "/file") end)
    git(wt, "add", "file")
    blocked("Uncommitted")
    commit(wt)
    blocked("Merge not confirmed No GitHub")
    git(repo, "remote", "add", "origin", "git@github.com:example/app.git")
    fail = true
    blocked("Cannot check merged PRs")
    fail = false
    blocked("No matching")
    local pr = {
      number = 7, state = "MERGED", headRefName = "feat/x",
      headRefOid = git(wt, "rev-parse", "HEAD"), headRepository = { nameWithOwner = "third/app" },
    }
    prs = { pr }
    blocked("No matching")
    pr.headRepository.nameWithOwner = "example/app"
    blocked("No matching", function() pr.state = "OPEN" end)
    assert(queries == 2)
    pr.state = "MERGED"
    commit(wt)
    blocked("No matching")
    pr.headRefOid = git(wt, "rev-parse", "HEAD")
    local ref = "refs/heads/feat/x"
    local remote = "refs/remotes/origin/feat/x"
    git(repo, "update-ref", remote, pr.headRefOid)
    local function deleted()
      assert(not notice and #helpers.worktrees(repo) == 1)
      assert(#helpers.checkout_rows(repo) == 2, "Main alone has no removal option")
      assert(not exec({ "test", "-d", wt }).ok)
      assert(exec({ "git", "-C", repo, "show-ref", "--verify", "--quiet", ref }).code == 1)
      assert(git(repo, "rev-parse", remote) == pr.headRefOid)
    end
    attempt("remove")
    assert(proof == "Merged in example/app#7" and queries == 2)
    assert(removals == 2 and saves == 1 and state.last[repo] == nil)
    deleted()

    git(repo, "update-ref", "refs/remotes/origin/trunk", pr.headRefOid)
    git(repo, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/trunk")
    git(repo, "worktree", "add", "-qb", "feat/x", wt, pr.headRefOid)
    state.last[repo] = "current"
    attempt("remove")
    assert(proof == "Merged into origin/trunk" and queries == 0)
    assert(saves == 1 and state.last[repo] == "current")
    deleted()

    -- A different commit or checkout must survive the gap between deletions.
    git(repo, "worktree", "add", "-qb", "feat/x", wt, pr.headRefOid)
    state.last[repo] = wt
    after_removal = function() git(repo, "update-ref", ref, "main") end
    attempt("remove")
    assert(notice:find("Branch not deleted") and state.last[repo] == nil and saves == 2)
    assert(git(repo, "rev-parse", ref) == git(repo, "rev-parse", "main"))
    git(repo, "update-ref", ref, pr.headRefOid)
    git(repo, "worktree", "add", "-q", wt, "feat/x")
    after_removal = function() git(repo, "worktree", "add", "-q", dir .. "/other", "feat/x") end
    attempt("remove")
    assert(notice:find("Branch in use elsewhere"))
    assert(git(repo, "rev-parse", ref) == pr.headRefOid)
  end

  local ok, err = pcall(test)
  rex, package.loaded.projects = original, loaded
  run("rm", "-rf", dir)
  assert(ok, err)
end

if rex then return suite end

-- POSIX runner for LuaJIT. Capture the status explicitly for Lua 5.1.
local function exec(argv)
  local args = {}
  for i, arg in ipairs(argv) do args[i] = "'" .. arg:gsub("'", "'\\''") .. "'" end
  local pipe = assert(io.popen(table.concat(args, " ") .. " 2>&1; echo ::$?"))
  local text = pipe:read("*a")
  pipe:close()
  local out, code = text:match("^(.*)::(%d+)\n$")
  return { ok = code == "0", code = tonumber(code), stdout = out, stderr = out }
end

-- Pass the fixture through without a JSON dependency. Rex tests the real codec.
local function identity(value) return value end
suite(".", exec, { encode = identity, decode = identity })
print("worktree removal ok")
