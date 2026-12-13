-- Worktree removal for rex-projects.
local M = {}

-- Keep dependencies on the project's internal helpers together.
local internal = require("projects")._internal or {}
local project_rows = internal.project_rows
local worktrees = internal.worktrees
local load_state = internal.load_state
local save_state = internal.save_state

return M
