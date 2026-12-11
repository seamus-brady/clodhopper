;;; clodhopper.el --- Mousemacs with Claude  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Clodhopper adds an AI layer and a terminal layer on top of
;; Mousemacs.  Load Mousemacs first, then (require 'clodhopper).

;;; Code:

(require 'mousemacs)

(defgroup clodhopper nil
  "Mousemacs with Claude."
  :group 'mousemacs
  :prefix "clodhopper-")

;; don't pop up a *Warnings* window when packages are natively
;; compiled in the background (the warnings are about package code)
(setq native-comp-async-report-warnings-errors 'silent)

(require 'clodhopper-ai)
(require 'clodhopper-terminal)

;;; The Clod menu, in the menu bar

(easy-menu-define clodhopper-menu global-map
  "The Clodhopper menu."
  '("Clod"
    ["Ask the Clod..." clodhopper-ask]
    ["Explain Selection" clodhopper-explain :active (use-region-p)]
    ["Rewrite Selection..." clodhopper-rewrite :active (use-region-p)]
    ["Chat Options..." gptel-menu]
    "--"
    ["Claude Code Panel" clodhopper-claude-code]
    ["Terminal Panel" clodhopper-terminal-toggle]
    "--"
    ["Set Up Claude API Key..." clodhopper-api-key-help]))

;;; ...and in the right-click (Edit) menu

(easy-menu-add-item nil '("edit") ["---" nil])
(easy-menu-add-item nil '("edit")
                    ["Ask the Clod..." clodhopper-ask])
(easy-menu-add-item nil '("edit")
                    ["Explain Selection" clodhopper-explain :active (use-region-p)])

(provide 'clodhopper)

;;; clodhopper.el ends here
