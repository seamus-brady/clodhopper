;;; clodhopper-welcome.el --- Claude on the welcome page  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Mousemacs's welcome page (shown at start-up when no file is open)
;; gets a Claude section: buttons to start Claude Code, a session or a
;; background session, or open the Clod Board; how many sessions are
;; open; and the todo list for Claude.

;;; Code:

(require 'clodhopper-terminal)
(require 'clodhopper-schedule)

;; from Mousemacs's mousemacs-welcome.el
(declare-function mousemacs-welcome-heading "mousemacs-welcome" (text))
(declare-function mousemacs-welcome-button "mousemacs-welcome" (label action &optional help))
(declare-function mousemacs-welcome-dim "mousemacs-welcome" (text))
(declare-function mousemacs-welcome-refresh "mousemacs-welcome" ())
(defvar mousemacs-welcome-title)
(defvar mousemacs-welcome-sections)

(defun clodhopper-welcome-section ()
  "Insert the Claude section of the welcome page."
  (mousemacs-welcome-heading "Claude")
  (if (not (executable-find clodhopper-claude-program))
      (progn
        (insert "  Claude Code isn't installed: ")
        (mousemacs-welcome-button "how to install it"
                                  (lambda () (browse-url "https://claude.com/claude-code")))
        (insert "\n"))
    (insert "  ")
    (mousemacs-welcome-button "Claude Code" #'clodhopper-claude-code
                              "Show Claude Code in the dock, with the last session used")
    (insert "    ")
    (mousemacs-welcome-button "New Session" #'clodhopper-new-claude-session
                              "Start another Claude Code session, in its own tab")
    (insert "    ")
    (mousemacs-welcome-button "New Background..." #'clodhopper-new-background-session
                              "Start a Claude Code session in the background")
    (insert "    ")
    (mousemacs-welcome-button "Clod Board" #'clodhopper-board-show
                              "Claude at a glance: sessions, activity, schedule, todos")
    (insert "\n\n  ")
    (let ((sessions (length (clodhopper--buffers 'claude))))
      (mousemacs-welcome-dim
       (pcase sessions
         (0 "No sessions open.")
         (1 "1 session open, in the dock.")
         (_ (format "%d sessions open, in the dock." sessions)))))
    (insert "\n")
    (when (file-exists-p (clodhopper-todo-file))
      (let ((left (seq-count (lambda (todo) (not (plist-get todo :done))) (clodhopper-todos))))
        (insert "  ")
        (mousemacs-welcome-button "Todo for Claude" #'clodhopper-todo-open "Open TODO.md")
        (mousemacs-welcome-dim (pcase left
                                 (0 ": nothing to do.")
                                 (1 ": 1 item to do.")
                                 (_ (format ": %d items to do." left))))
        (insert "\n")))
    (insert "\n  ")
    (mousemacs-welcome-dim "Select some text and right-click > Ask the Clod to ask Claude about it.")
    (insert "\n")))

(with-eval-after-load 'mousemacs-welcome
  (setq mousemacs-welcome-title "Clodhopper")
  (add-to-list 'mousemacs-welcome-sections #'clodhopper-welcome-section)
  ;; redraw once sessions have been reopened, at the end of start-up
  (add-hook 'emacs-startup-hook #'mousemacs-welcome-refresh 90))

(provide 'clodhopper-welcome)

;;; clodhopper-welcome.el ends here
