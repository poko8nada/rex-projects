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
    local select_main, lock_before_removal
    local prs, fail, queries, removals, saves = {}, false, 0, 0, 0
    local state = { projects = { repo }, last = { other = "untouched" } }

    local function pick(spec)
      if spec.placeholder == "Choose a project" then
        assert(#spec.items == 1 and spec.items[1].id == repo)
        return repo
      elseif spec.placeholder == "Choose a worktree" then
        assert(#spec.items == 1 and spec.items[1].id == wt)
        assert(spec.items[1].subtitle == "./work tree")
        return select_main and repo or wt
      elseif spec.items[1].id == "keep" then
        assert(spec.title:find("feat/x", 1, true))
        assert(spec.items[1].id == "keep" and spec.items[2].id == "remove")
        assert(spec.items[2].subtitle:find(".env", 1, true))
        assert(spec.items[1].detail == "Usage not checked")
        proof = spec.placeholder
        if change then change() end
        return choice
      end
      notice = spec.items[1].title .. " " .. (spec.items[1].subtitle or "")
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
      end
      return exec(argv)
    end

    rex = {
      exec = command, json = json, ui = { pick = pick }, bind = function() end,
      action = function(spec) if spec.name == "remove_worktree" then action = spec end end,
    }
    local projects = dofile(root .. "/projects.lua")
    package.loaded.projects = projects
    local helpers = projects._internal
    -- Git resolves symlinks in the temporary path for both checkouts.
    local trees = helpers.worktrees(repo)
    repo, wt = trees[1].path, trees[2].path
    state.projects[1] = repo
    state.last[repo] = wt
    helpers.project_rows = function() return { { id = repo }, { id = "\0add" } } end
    helpers.load_state = function() return state end
    helpers.save_state = function() saves = saves + 1 end
    dofile(root .. "/remove_worktree.lua")
    assert(action and not pcall(action.run, { server = "remote" }))

    local function attempt(answer, during)
      choice, change, notice, proof, queries = answer, during, nil, nil, 0
      action.run({})
      assert(state.projects[1] == repo and state.last.other == "untouched")
    end

    local function blocked(reason, during)
      local before = removals
      attempt("remove", during)
      assert(notice and notice:find(reason, 1, true), reason .. ": " .. tostring(notice))
      assert(removals == before and saves == 0 and state.last[repo] == wt)
      assert(#helpers.worktrees(repo) == 2)
    end

    attempt(nil)
    assert(proof == "Merged into main" and queries == 0)
    attempt("keep")
    assert(removals == 0 and saves == 0 and state.last[repo] == wt)

    select_main = true
    blocked("Main worktree")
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
    blocked("locked")
    git(repo, "worktree", "unlock", wt)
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
    attempt("remove")
    assert(proof == "Merged in example/app#7" and queries == 2)
    assert(removals == 2 and saves == 1 and state.last[repo] == nil)
    assert(#helpers.worktrees(repo) == 1 and not exec({ "test", "-d", wt }).ok)
    assert(git(repo, "rev-parse", "refs/heads/feat/x") == pr.headRefOid)

    git(repo, "worktree", "add", "-q", wt, "feat/x")
    git(repo, "update-ref", "refs/remotes/origin/trunk", pr.headRefOid)
    git(repo, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/trunk")
    state.last[repo] = "current"
    attempt("remove")
    assert(proof == "Merged into origin/trunk" and queries == 0)
    assert(#helpers.worktrees(repo) == 1 and saves == 1 and state.last[repo] == "current")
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
