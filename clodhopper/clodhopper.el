;;; clodhopper.el --- Mousemacs with Claude  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Clodhopper adds Claude Code and a terminal on top of Mousemacs.  Load Mousemacs first, then (require 'clodhopper).

;;; Code:

(require 'mousemacs)

(defgroup clodhopper nil
  "Mousemacs with Claude."
  :group 'mousemacs
  :prefix "clodhopper-")

;; don't pop up a *Warnings* window when packages are natively
;; compiled in the background (the warnings are about package code)
(setq native-comp-async-report-warnings-errors 'silent)

(require 'clodhopper-terminal)
(require 'clodhopper-api)
(require 'clodhopper-sessions)
(require 'clodhopper-schedule)
(require 'clodhopper-background)
(require 'clodhopper-board)
(require 'clodhopper-ide)

;;; The Clod menu, in the menu bar

(easy-menu-define clodhopper-menu global-map
  "The Clodhopper menu."
  '("Clod"
    ["Clod Board" clodhopper-board-toggle
     :help "Claude at a glance: sessions, activity, schedule, todos, setup"]
    "--"
    ["Claude Code Panel" clodhopper-claude-code]
    ["New Claude Code Session" clodhopper-new-claude-session]
    ["Terminal Panel" clodhopper-terminal-toggle]
    ["New Background Session..." clodhopper-new-background-session
     :help "Start a Claude Code session in the background (claude --bg)"]
    ["Agent View" clodhopper-agent-view
     :help "Claude Code's background sessions (claude agents)"]
    "--"
    ["Send to Claude Code" clodhopper-send-to-claude :active (use-region-p)]
    ["Paste Image to Claude" clodhopper-paste-image]
    ["Interrupt Claude" clodhopper-interrupt-claude
     :active (clodhopper--buffers 'claude)]
    ["Close Claude Session..." clodhopper-close-claude-session
     :active (clodhopper--buffers 'claude)]
    "--"
    ["Show Bench in File Explorer" clodhopper-show-bench]
    ["Show Workspace in File Explorer" clodhopper-show-workspace]
    ["Todo for Claude..." clodhopper-todo-add]
    ["Schedule a Prompt..." clodhopper-schedule-add]
    ["Load Claude's Tools at Start-up" clodhopper-toggle-claude-tools
     :style toggle :selected clodhopper-load-claude-tools]
    ["Reopen Claude Sessions at Start-up" clodhopper-toggle-reopen-sessions
     :style toggle :selected clodhopper-reopen-sessions]))

;;; ...and in the right-click (Edit) menu

(easy-menu-add-item nil '("edit") ["---" nil])
(easy-menu-add-item nil '("edit")
                    ["Send to Claude Code" clodhopper-send-to-claude :active (use-region-p)])
(easy-menu-add-item nil '("edit")
                    ["Paste Image to Claude" clodhopper-paste-image])

;;; Claude's own Emacs tools, from its workspace

(clodhopper-load-tools t)

;;; Scheduled prompts run while Emacs is open

(clodhopper-schedule-start)

;;; Claude Code's editor connection: the selection, diffs to approve

(clodhopper-ide-start)

(provide 'clodhopper)

;;; clodhopper.el ends here
