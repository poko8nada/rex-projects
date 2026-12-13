-- Run with rex do test/remove_worktree_host.lua from the repository root.
local here = debug and debug.getinfo and debug.getinfo(1, "S").source:match("^@(.*)/test/[^/]+$") or "."
local suite = dofile(here .. "/test/remove_worktree.lua")
suite(here, rex.exec, rex.json)
return "worktree removal host ok"
