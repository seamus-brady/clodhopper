# Clodhopper

[![CI](https://github.com/seamus-brady/clodhopper/actions/workflows/ci.yml/badge.svg)](https://github.com/seamus-brady/clodhopper/actions/workflows/ci.yml)

[Mousemacs](https://github.com/seamus-brady/mousemacs) with Claude. Clodhopper is a mouse-friendly Emacs with [Claude Code](https://claude.com/claude-code) and a terminal built in.

Mousemacs is the base layer: Clodhopper loads it as a git submodule, so everything in Mousemacs (tabs, Ctrl keys, the right-click menu, the file explorer) works the same here.

Claude Code runs in the editor's dock, and it can script and extend the editor it runs in: it opens files, shows you diffs and results as tabs, starts other sessions and terminals, and writes its own Emacs tools.

> **A personal setup.** Clodhopper is my own Emacs config, shared as-is in case it's useful. Borrow from it freely, but expect it to change without notice, and there's no support. It runs Claude Code in **auto** mode by default (see below for how to change that), and it relies on Claude Code's undocumented editor connection, which a Claude Code update could break.

## Install (or a new machine)

1. Install Emacs 28 or later, [Claude Code](https://claude.com/claude-code) (log in to it once), and the tools the terminal builds itself with: `brew install cmake libtool` on a Mac (`apt install cmake libtool-bin` on Debian/Ubuntu). [vterm](https://github.com/akermu/emacs-libvterm), the terminal, is a real terminal emulator, so Claude Code draws properly.
2. Back up any Emacs config you have, then clone Clodhopper, with Mousemacs:

   ```
   git clone --recurse-submodules https://github.com/seamus-brady/clodhopper.git ~/.emacs.d
   ```
3. Run the setup command. It checks the tools, clones your `clod-workspace` repo into `~/Clod/workspace` (or starts a fresh one), creates `~/Clod/bench`, and links the **clodhopper** skill into Claude Code. It's safe to run again, and `--check` only reports:

   ```
   ~/.emacs.d/bin/clodhopper-setup
   ```
4. Start Emacs. The first start takes a few moments while it installs packages and builds vterm.

## The Clod menu

| Menu item | What it does |
|---|---|
| Claude Code Panel | Shows or hides Claude Code in the dock, with the session you used last. Claude Code starts in Claude's workspace (see below). |
| New Claude Code Session | Starts another Claude Code session, as another tab in the dock. |
| Terminal Panel | Shows or hides a terminal, in the dock. |
| New Background Session... | Starts a Claude Code session in the background (`claude --bg`), from a prompt, a name and a folder. It shows on the Board's Background section and gets ● when it's done. |
| Agent View | Opens Claude Code's agent view (`claude agents`) in a dock tab, to start and manage background sessions. |
| Paste Image to Claude | Pastes the image on the clipboard (e.g. a screenshot) into Claude Code: it's saved on the bench and its path pasted in. Also in the right-click menu. |
| Interrupt Claude | Interrupts the Claude Code session on screen (or the last one used), like pressing Esc in it. |
| Close Claude Session... | Closes that session, after asking. Claude Code keeps the conversation: `claude --resume` finds it. |
| Send to Claude Code | Pastes the selected text into Claude Code, with the file and line numbers it came from, so you can ask about it. Nothing is sent until you type your question and press Return. Also in the right-click menu. |
| Show Bench in File Explorer | Shows Claude's clones of the repos it works on (see below). |
| Show Workspace in File Explorer | Shows Claude's rules, notes and plans. |

Claude Code sessions and the terminal are tabs in the Mousemacs **dock**, below the files (or on the right: right-click > Window > Dock on the Right), next to output such as warnings. Files stay in the editor above, so a file opened from the dock opens there. Drag the dock's edge to resize it, and right-click a tab to move it between the dock and the editor, e.g. to give a Claude session the full width. Right-click a session's tab and choose **Rename Tab...** to name it, e.g. "Claude: website". Claude Code uses the same name (in agent view and `claude --resume`): a new session gets its tab's name, and renaming the tab renames the session, as soon as its prompt is empty. Send to Claude Code goes to the session on screen, or else the one you used last. Inside a terminal, Ctrl keys go to the program running in it; Ctrl-Tab still moves between tabs, and Ctrl-V, Cmd-V and Edit > Paste paste into the program. The mouse works as in a file: drag to select and copy, right-click for the menu, scroll back through the output with the wheel.

The first time Claude Code runs in a folder it asks whether you trust the folder. Send to Claude Code waits for you to answer before pasting.

## Colours

Clodhopper uses its own theme, `clodhopper-terminal` (`themes/`): black text on pale yellow, with a darker yellow selection, like a custom macOS Terminal profile. Terminals use macOS Terminal's standard colours, which stay readable on yellow; Claude Code's light theme suits it. Choose another theme with Options > Customize Emacs > Custom Themes, or set `mousemacs-theme` in `init.el`.

## Claude's folder

Claude Code works from its own folder, `~/Clod` (set `clodhopper-clod-dir` to change it):

```
~/Clod/
  workspace/   where Claude Code starts: CLAUDE.md (its rules), notes and plans, in a git repo
  bench/       Claude's clones of the GitHub repos it works on (not in git, can be deleted)
```

The workspace's `CLAUDE.md` tells Claude how to use the bench (clone there, work on a branch, open a PR), and its `.claude/settings.json` lets Claude work in `../bench`. Without a workspace, Claude Code starts in the current project instead.

**Needs you.** A Claude Code tab gets a **●** when its session needs you (a permission question, or waiting for input) or has finished, while you're looking at something else; it goes when you look at the tab. **Sessions come back.** The sessions open when Emacs closes are reopened at the next start (`claude --resume`), as dock tabs with their names, unless one is already running elsewhere (another Emacs, a terminal, the background); Clod > **Reopen Claude Sessions at Start-up** turns that off. Both work through Claude Code's hooks, set in the workspace's `.claude/settings.json` (and the setup command's starter workspace): each runs `clod hook`, which tells Emacs which tab it is and what happened.

Sessions Clodhopper starts run in Claude Code's **auto** mode: they work without stopping to ask, and Claude Code's safety check reviews each action. Set `clodhopper-claude-permission-mode` to `nil` for Claude Code's default, which asks before each edit and command; Shift+Tab in a session changes its mode. `clod claude` sessions take the mode of the session that starts them.

Clod > **Load Claude's Tools at Start-up** turns loading those tools on or off. Starting Emacs with `CLODHOPPER_NO_TOOLS=1` skips them once, for example if one breaks start-up.

Claude can also shape the editor it runs in. It reaches the running Emacs with `emacsclient`, to look around and show you things, and it keeps the Emacs tools it writes in `workspace/emacs/`. Clodhopper loads them at start-up, skipping (with a warning) any that fail.

## The Clod Board

Clod > **Clod Board** opens a sidebar on the right showing what Claude is doing, live:

- **Sessions:** each Claude Code session's state (working, needs you, done), mode, cost and context use, with Show, Stop, Send and Close buttons, plus its subagents, its task list and any prompts it has scheduled for itself.
- **Background:** Claude Code's background sessions (started with `claude --bg` or from agent view), read from `claude agents --json`, with Attach (opens the session in a dock tab), Logs (its recent screen, in a dock terminal tab) and Stop, and New Background and Agent View buttons. They have no tab, so this is the only place Clodhopper shows them. A session that finishes or needs you gets ● (on its tab instead, if it's attached), and a message, even with the Board closed.
- **Activity:** files edited and commands run, newest first, with Open and Diff buttons.
- **Scheduled:** prompts Clodhopper sends at set times while Emacs is open (`schedule.json` in the workspace), with Run Now, Add and Edit.
- **Todo for Claude:** your checklist for Claude (`TODO.md` in the workspace), with boxes to tick. Claude reads it and ticks what it has done.
- **Claude setup:** skills, MCP servers (Check runs `claude mcp list`), hooks, `CLAUDE.md`, memory and Claude's Emacs tools.

It's fed by Claude Code's hooks and its status line (set in the workspace's `.claude/settings.json`), which run `clod hook` and `clod status-line`. Drag its edge to resize it.

## Claude Code's editor connection

Claude Code connects to Clodhopper the way it connects to VS Code:

- **It sees your selection.** As you select text (or move the cursor) in a file, Claude Code's prompt shows "⧉ N lines selected", and Claude gets the text, with no need to send it.
- **Its proposed edits arrive as diffs**, in a "Proposed: FILE" tab with **Accept** and **Reject** buttons at the top, when it asks permission to edit (not in auto mode, which edits without asking). Accept lets Claude Code write the file; closing the tab rejects.

That's all it does, on purpose: anything offered through it may be described to Claude in every session, which costs context; the rest of the editor is scripted with `clod`, which costs nothing until used.

Emacs runs one local server (127.0.0.1, a random port) that every Clodhopper session connects to, found through a lock file in `~/.claude/ide/` with a secret token. Connections without the token, or from web pages, are refused. Claude can't open or save your files, or run code, through it. The protocol isn't documented by Anthropic; this follows [claudecode.nvim's write-up](https://github.com/coder/claudecode.nvim/blob/main/PROTOCOL.md). Set `clodhopper-ide` to nil to turn it off.

## Scripting: the `clod` command

Clodhopper's terminals have a `clod` command for scripting the editor. Claude Code uses it to show you things; you can too.

```
clod tabs                                    # what's open, in the editor and the dock
clod open src/app.py:42                      # open a file at a line
git diff | clod show "Changes" --diff        # show text as a read-only tab (--dock for the dock)
clod terminal "Tests" -- npm test            # a terminal tab in the dock, running a command
clod claude "Claude: docs" < prompt.txt      # another Claude Code session (named, in your mode)
clod send "Claude: docs" --enter --wait <<< "Next"   # message it and wait for the reply
clod status NAME                             # a session's state: working, waiting, done
clod send NAME --enter <<< "make"            # type into a terminal tab
clod read NAME                               # a tab's text, unsaved changes too
clod selection                               # what you're looking at, and your selection
clod focus|close NAME, clod move NAME dock|editor [--focus], clod rename NAME NEW
clod dock show|hide|bottom|right
clod message TEXT
echo '(emacs-version)' | clod eval           # anything else, in Emacs Lisp
```

`clod` prints JSON and never takes focus unless given `--focus`. It enforces the house rules rather than trusting the caller:
- it never closes or overwrites unsaved work, files and Untitled buffers alike;
- `show` only replaces views it made;
- running terminals close only with `--force`;
- anything that would ask you a question in Emacs fails instead of hanging. The same operations are Lisp functions (`clodhopper-api-open` and so on) for tools. The **clodhopper** skill (`skills/clodhopper/`, linked into Claude Code by the setup command) teaches Claude these words and commands. It lives here, next to `clod`, so the two change together.

## Development

Run the tests with `make test`. This loads the config in a sandbox (`.test-home/`, ignored by git), so your own Emacs setup is not touched. `make clean` removes the sandbox.

To move to a newer Mousemacs:

```
git -C mousemacs pull origin master
git add mousemacs
```

Tests run on GitHub Actions for every push and pull request, on Emacs 28 to 31.

## Licence

MIT, like Mousemacs: see [LICENSE](LICENSE).
