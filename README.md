# rex-projects

A [Rex](https://www.superlogical.com/rex) Lua script that adds **New Session in Project…** (`⌥⌘N`).

1. **Pick a project** from a list you keep, or choose **Add project…**. That opens a folder browser: Return on a repository adds it, Return on any other folder opens it, the first row adds the folder you're in, and typing a path jumps straight there.
2. **Pick where to work:** the current checkout, a worktree the project already has, or **New worktree…**. The choice you made last for a project is listed first next time.
3. For a new worktree, **name the branch**, then **pick what it starts from** (the current branch, the remote's default branch, or any local branch). An existing branch skips that last prompt.

Rex then opens a session in that folder. **Remove Project from List…** forgets a project without touching its folder.

Press **Esc** to go back one step, or to exit from the project picker. Going back from the base picker restores the branch name you entered.

## Install

Save `projects.lua` next to your `init.lua` (`~/.config/rex/` on macOS and Linux) and add this line to `init.lua`:

```lua
require("projects")
```

Servers older than control API revision 17 have no `rex.ui`; the script then does nothing.

## Remove a merged worktree (optional)

This fork adds **Remove worktree…** to the checkout picker in **New Session in Project…**. To enable it, save `remove_worktree.lua` next to `projects.lua` and add this line **after** your existing `projects` setup in `init.lua`:

```lua
require("remove_worktree")
```

Press `⌥⌘N`, choose a project, then select **Remove worktree…** at the bottom of the list and choose a linked worktree. The removal option only appears for projects with linked worktrees. **Removal deletes both the folder and its local branch**, not the remote branch or the project registration. The main worktree is never offered. The command protects `main`, `master`, and the default branches named by `origin/HEAD` and `upstream/HEAD`. The command refuses locked, missing or detached worktrees, as well as those with uncommitted changes or untracked files.

Removal requires one of the following:

- The worktree's HEAD is in the history of the default branch of `origin` or `upstream`. The check uses local remote-tracking refs without fetching. If neither remote HEAD is set, it checks local `main` and `master`.
- A merged GitHub PR matches the branch name and exact HEAD commit. Only this fallback requires the GitHub CLI (`gh`) with access to the repositories. Both the PR's source and target must be GitHub repositories configured as `origin` or `upstream`.

**Keep worktree** or Esc returns to the list of linked worktrees. Closing a refusal message also lets you choose another worktree.

**Before confirming**, save your work, stop processes and close sessions using the folder. The command does not check whether it is in use. Back up any ignored files you need, such as `.env`, because Git may delete them too.

After confirmation, the command rechecks the worktree and runs `git worktree remove` without `--force`. It then checks for other worktrees using the branch and deletes the local ref with `git update-ref -d` only if it still points to the confirmed commit. This also works for a matching squash-merged PR. Branch-specific Git configuration may remain. If the second step fails, the folder is already gone and Rex reports why the branch was not deleted.

## Configure

All settings are optional.

```lua
require("projects").setup{
  key       = "alt+cmd+n",        -- false binds no key
  worktrees = "~/.rex/worktrees", -- new worktrees go in <dir>/<project>/<branch>
  roots     = { "~/Code" },       -- folders whose repositories are listed without adding them
}
```

`REX_WORKTREES` and `REX_PROJECTS` set the worktree folder and one scan root when `setup` doesn't.

The project list and each project's last choice are kept in `projects.json` under your config folder (`$XDG_CONFIG_HOME/rex`, `~/.config/rex`, or `%APPDATA%\rex` on Windows).

## What it needs

- Git 2.x on the server's `PATH`. A folder that is not a repository still works, as a plain folder.
- The projects live on the machine that runs the Rex server. A session on another host is refused.
- Everything runs through `rex.exec` with argument lists, never a shell, so paths with spaces or quotes are safe.

Tested on macOS with Git 2.54. Windows and Linux code paths (`cmd`, `dir`, `%APPDATA%`) follow the same logic but have not been run.
