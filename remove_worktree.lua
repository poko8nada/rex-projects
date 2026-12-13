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

return M
