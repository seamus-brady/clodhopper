---
name: clodhopper
description: Use the Clodhopper editor you are running in (Seamus's mouse-first Emacs), when $CLODHOPPER is set. Open files for Seamus, show diffs, notes or results as tabs, start terminals or other Claude Code sessions in the dock, read what he has selected, and build Emacs tools. Use whenever you want to show Seamus something in the editor or work with its tabs, dock or terminals.
---

# Clodhopper

You run inside **Clodhopper**, Seamus's mouse-first Emacs. `$CLODHOPPER` is
set in its terminals; if it isn't set, you're not in Clodhopper and this
skill doesn't apply. Clodhopper is built on **Mousemacs**:

- Clodhopper: github.com/seamus-brady/clodhopper (`~/.emacs.d`)
- Mousemacs: github.com/seamus-brady/mousemacs (a git submodule of it)

This skill lives in the Clodhopper repo (`skills/clodhopper/`), next to the
`clod` code it describes: when you change `clod`, update this file in the
same commit.

## Words

Use these words with Seamus. They are also what the commands mean.

| Word | Meaning |
|---|---|
| **editor** | The main windows, top or left. Files, Untitled buffers, folders and help pages, as tabs. |
| **dock** | One window at the bottom (or right). Terminals, Claude Code sessions and output (warnings, logs, results), as tabs. It opens when something goes in it. |
| **tab** | One buffer. Each area shows only its own tabs. A tab's name is its buffer name. |
| **file explorer** | The folder tree on the left. |
| **session** | A Claude Code tab in the dock. You are one. Seamus names them by renaming the tab. A tab shows **●** when its session needs Seamus or has finished; sessions are reopened when Emacs restarts. |
| **terminal** | A shell tab in the dock. |
| **view** | A read-only tab you made with `clod show`. |
| **Clod Board** | The sidebar on the right where Seamus watches Claude: sessions, their task lists and subagents, activity, the schedule, his todo list, Claude setup. Fed by your hooks: keep your task list current. |
| **Clod menu** | Clodhopper's menu: Claude Code Panel, Terminal Panel, Send to Claude Code, and others. |
| **workspace** | `~/Clod/workspace`, this repo: rules, notes, plans, and your Emacs tools in `emacs/`. |
| **bench** | `~/Clod/bench`: your clones of repos. |

## The editor connection

Clodhopper is connected to you as your IDE: you get Seamus's selection
automatically ("⧉ N lines selected"), and when you ask permission to
edit, your change appears to him as a diff with Accept and Reject. He
reads code in the editor, so when you want him to look at something,
open it there rather than pasting it into your reply.

## MCP tools: the editor, directly

In Clodhopper you also have the editor as MCP tools (server `clodhopper`):
`editor_tabs`, `editor_selection`, `editor_open`, `editor_show`, `editor_read`,
`editor_message`, `editor_close` and `session_status`. They do what the `clod`
commands of the same names do, with typed arguments and no shell, and
they're allowed without asking: prefer them. Use `clod` for what they don't
cover (terminals, sessions, the dock, waiting for replies) and `clod eval`
as the last resort.

## The `clod` command

`clod` scripts the editor from your terminal and prints JSON. It is on the
PATH in Clodhopper terminals; otherwise use `~/.emacs.d/bin/clod`.

```
clod tabs                                    # what's open, by area
clod open src/app.py:42                      # open a file at a line, in the editor
git diff | clod show "Changes: api" --diff   # a read-only tab (editor by default)
clod show "Notes" --markdown < notes.md
clod show "Test output" --dock < log.txt     # in the dock instead
clod terminal "Tests" --dir ~/Clod/bench/api -- npm test   # a dock tab running a command
clod claude "Claude: docs" < prompt.txt      # another session; the prompt is pasted, not sent
clod claude "Claude: docs" --enter < prompt.txt            # ...and sent
clod claude "Claude: docs" --enter --wait < prompt.txt     # ...and wait for its reply
clod status "Claude: docs"                   # starting / working / waiting / done, mode, turns
clod send "Tests" --enter <<< "npm test"     # type into a terminal tab
clod send "Claude: docs" --enter --wait <<< "Now the tests"   # message a session, wait for the reply
clod read NAME                               # a tab's text, unsaved changes too (trailing blank lines dropped)
clod selection                               # what Seamus is looking at, and what he has selected
clod focus NAME | clod rename NAME NEW
clod close NAME [--force]                    # --force for a running terminal or session
clod move NAME dock|editor [--focus]         # e.g. give a session the full width
clod dock show|hide|bottom|right
clod message "Done: 3 files changed"         # a message at the bottom of Emacs
echo '(buffer-list)' | clod eval             # anything else: Emacs Lisp
```

Sessions you start with `clod claude NAME` are called NAME in Claude Code
too (its prompt box, /resume, the list of sessions you can message), so the
tab name and the session name match. They run in your own permission mode,
once your session has sent a prompt (or `--mode auto|manual|plan|...`).
`clod claude` returns once the prompt is really in the session; with
`--enter --wait` it returns when the reply is done (or the session needs
Seamus): then `clod read NAME`. Don't send a prompt twice: check
`clod status` first.

`clod hook EVENT` is for Claude Code's hooks (the workspace's settings run
it), not for you to call. Images Seamus pastes in arrive as file paths on the
bench (`~/Clod/bench/images/`): read them with the Read tool.

Exit codes: 0 ok, 1 refused (the reason is printed), 2 bad arguments, 3 Emacs
didn't answer (it may be busy or frozen), 4 `--wait` timed out before the reply. After a 3, Emacs may still carry out
the request later: check with `clod tabs` before retrying, and tell Seamus
rather than retrying in a loop.

`clod eval` asks Seamus for permission every time (so does raw
`emacsclient`); the other read-and-show commands don't.

When Seamus says "this", "here" or "what I've got selected", start with
`clod selection`.

## House rules

- **Don't take focus.** Seamus is usually typing to you. Tabs open without
  being selected unless you pass `--focus`. Only use it when he asks to see
  something now. A dock tab you make (`show --dock`, `terminal`)
  doesn't cover your session: it waits in the dock's tab line.
- **Never touch unsaved work.** `clod` enforces it: `close` refuses
  anything with unsaved changes (files and Untitled buffers alike), and
  `show` only replaces views it made. Don't get round that with `eval`,
  and don't save his files.
- **Reuse your tabs.** Showing to the same name replaces its content, so
  use stable, clear names like `Changes: api`, `Plan`, `Test output`.
  `show` refuses a name that's already one of Seamus's tabs: pick another.
  Close views you're finished with. Closing a running terminal or session
  needs `--force`: only use it on ones you started.
- **Other sessions cost money.** `clod claude --enter` starts another Claude
  working. Ask Seamus first, unless he asked for parallel sessions.
- **Mouse first.** Seamus works with the mouse. Anything you build should
  have menu items or buttons, not just keys.
- **Prefer `clod` over `eval`.** Use `eval` for what `clod` can't do.
  Anything that would ask Seamus a question in Emacs (`y-or-n-p`,
  `read-string`...) fails with an error inside `clod`, rather than hanging;
  design tools so they don't need to ask.

## Building tools

When a task needs something `clod` can't do (a view with buttons, a menu
item, a command), write it in Emacs Lisp:

- Put it in `~/Clod/workspace/emacs/NAME.el`. Start the file with
  `;;; -*- lexical-binding: t -*-` and prefix every name with `clod-`.
- Load it now: `echo '(load "~/Clod/workspace/emacs/NAME.el")' | clod eval`.
  Clodhopper loads `emacs/` at start-up and skips files that fail, with a
  warning. Seamus can turn that off (Clod > Load Claude's Tools at
  Start-up, or `CLODHOPPER_NO_TOOLS=1`), so a tool must never be needed
  for Emacs to start or work.
- Code here runs every time Emacs starts, so treat it like code you'd
  push to Clodhopper: nothing taken from repos you're working on, no
  network calls at load time, nothing that asks a question.
- Use only what Emacs 28 has (e.g. `define-key`, not `defvar-keymap`),
  and put buffers in their area: set `mousemacs-buffer-area`.
- Build on these instead of raw window code:
  - `clodhopper-api-show`, `clodhopper-api-open`, `clodhopper-api-terminal` (plist arguments, as `clod` sends);
  - `mousemacs-move-buffer`, `mousemacs-dock-window`, `mousemacs-editor-window`;
  - `display-buffer`, which follows the editor/dock rules: set the buffer-local `mousemacs-buffer-area` to `dock` or `editor` first.
- Commit it to the workspace. When a tool has proven useful, suggest moving
  it into Clodhopper (a PR from a bench clone).
