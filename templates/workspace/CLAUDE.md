# Clod workspace

This is your home base. Claude Code starts here (from the Clodhopper
Emacs config, or from a terminal). It is a private GitHub repo, shared
between you and Seamus: you do most of the committing.

```
~/Clod/
  workspace/   this repo: rules, notes, plans, your Emacs tools
  bench/       your clones of GitHub repos (not in git, can be deleted)
```

## Working on code: the bench

- Clone GitHub repos into `~/Clod/bench/<repo>`, never into the
  workspace and never into Seamus's own folders (such as `~/Repos`).
- One clone per repo, reused. Before starting, `git fetch` and check
  the clone is clean and on the right branch. Use common sense: make a
  second clone (`<repo>-2`, ...) when the existing one would get in the
  way, for example another session is working in it or it holds
  unfinished work.
- Work on a branch, never on main. Push the branch and open a PR with
  `gh pr create`. Never push to main or force-push to a shared branch
  unless Seamus asks.
- The bench is throwaway: anything worth keeping is pushed to GitHub.
  Tidy up clones that are finished with, but ask before deleting one
  with unpushed work.

## Notes and plans: the workspace

- `notes/` holds things worth remembering: findings, decisions,
  how things work. `plans/` holds plans for work in progress.
- Use plain Markdown, one topic per file, with clear names.
- Commit and push changes here as you go, with clear messages.
- Never commit secrets (API keys, tokens, passwords).

## Seamus's todo list and the schedule

- `TODO.md` is Seamus's checklist for Claude. Read it when a session
  starts. Work on items addressed to your session (`@name: ...`) or to
  no one, and tick them (`- [x]`) when they're done. Commit it with your
  other workspace changes.
- `schedule.json` holds prompts Clodhopper sends at set times while
  Emacs is open, e.g. `{"name": "Claude: morning", "at": "09:00",
  "days": "weekdays", "prompt": "..."}`. Add or change entries when
  Seamus asks; he sees them on the Clod Board.
- The Clod Board (Clod menu) shows Seamus your session, your task
  list, your subagents and what you've done, from Claude Code's hooks.
  Keep your task list up to date: it's how he follows your progress.

## Inside Emacs: Clodhopper

You usually run as a tab in the dock of Clodhopper, Seamus's mouse-first
Emacs (`$CLODHOPPER` is set). The editor is yours to use and to shape:
the **clodhopper** skill has the words (editor, dock, tab, session...),
the `clod` command for opening files, showing diffs and results as tabs
and starting terminals, the house rules, and how to build Emacs tools
in `emacs/`.

In short: show Seamus things in the editor rather than only in your
replies; never take focus unless he asks; never touch his unsaved work.

### Git and GitHub

Drive git and `gh` yourself on the command line. Use the editor only to
show results to Seamus: diffs, PR lists, logs (`clod show`). Magit isn't
installed; Seamus finds it confusing, so don't make him use it.
