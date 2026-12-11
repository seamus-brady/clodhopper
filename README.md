# Clodhopper

[![CI](https://github.com/seamus-brady/clodhopper/actions/workflows/ci.yml/badge.svg)](https://github.com/seamus-brady/clodhopper/actions/workflows/ci.yml)

[Mousemacs](https://github.com/seamus-brady/mousemacs) with Claude. Clodhopper is a mouse-friendly Emacs with an AI layer and a terminal layer on top.

Mousemacs is the base layer: Clodhopper loads it as a git submodule, so everything in Mousemacs (tabs, Ctrl keys, the right-click menu, the file explorer) works the same here.

## Install

- Install Emacs 28 or later.
- Back up your current Emacs config.
- Clone Clodhopper, with its Mousemacs submodule:

```
git clone --recurse-submodules https://github.com/seamus-brady/clodhopper.git ~/.emacs.d
```

- Restart Emacs. The first start takes a few moments while it downloads and installs all packages.

## The Clod

Everything is in the **Clod** menu. The first two items are also in the right-click menu.

| Menu item | What it does |
|---|---|
| Ask the Clod... | Opens a chat with Claude on the right. Any selected text is quoted in it. Send with Ctrl-c Return. |
| Explain Selection | Asks Claude to explain the selected text. |
| Rewrite Selection... | Asks Claude to rewrite the selected text, then shows the change to accept or reject. |
| Chat Options... | Model, system prompt and other chat settings (the gptel menu). |
| Claude Code Panel | Runs [Claude Code](https://claude.com/claude-code) in a panel on the right, in the current project. Choose it again to hide the panel. |
| Terminal Panel | A terminal at the bottom of the window. Choose it again to hide it. |

The chat, Claude Code and the terminal each have a tab (**The Clod**, **Claude Code**, **Terminal**), like any file, so you can switch to them, close them and drag them with the tabs. Inside a terminal, Ctrl keys go to the program running in it; Ctrl-Tab still moves between tabs.

The chat uses Claude Opus 5.5 by default. Set `clodhopper-model` to change it.

### Claude API key

The chat needs a Claude API key from https://platform.claude.com. Either add it to your shell profile (`~/.zshrc`) and restart Emacs:

```
export ANTHROPIC_API_KEY=sk-ant-...
```

or add this line to `~/.authinfo` (or the encrypted `~/.authinfo.gpg`):

```
machine api.anthropic.com login apikey password sk-ant-...
```

The Claude Code panel doesn't need a key: it uses your Claude Code login.

## Development

Run the tests with `make test`. This loads the config in a sandbox (`.test-home/`, ignored by git), so your own Emacs setup is not touched. No test calls the Claude API. `make clean` removes the sandbox.

To move to a newer Mousemacs:

```
git -C mousemacs pull origin master
git add mousemacs
```

Tests run on GitHub Actions for every push and pull request, on Emacs 28 to 31.
