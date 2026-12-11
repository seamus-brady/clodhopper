;;; clodhopper-terminal.el --- Terminal and Claude Code panels  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; A terminal panel below the file windows, and a Claude Code panel on
;; the right.  Both use eat, a terminal written in Emacs Lisp (no
;; compiling needed), so full-screen programs like Claude Code work.

;;; Code:

(require 'project)
(require 'clodhopper-panel)

(use-package eat :ensure t)
(require 'eat)

(defcustom clodhopper-claude-program "claude"
  "The Claude Code command."
  :type 'string
  :group 'clodhopper)

(defun clodhopper--shell ()
  "The user's shell."
  (or explicit-shell-file-name (getenv "SHELL") shell-file-name "/bin/sh"))

(defun clodhopper--project-dir ()
  "The current project's root, or the current directory."
  (let ((project (project-current)))
    (if project (project-root project) default-directory)))

;; In a terminal, Ctrl keys go to the program running in it (Ctrl-A,
;; Ctrl-E, Ctrl-R... in the shell and Claude Code), not to the
;; Mousemacs shortcuts.  Click another window to leave the terminal.
(defun clodhopper--terminal-keys ()
  (setq-local override-global-mode nil))
(add-hook 'eat-mode-hook #'clodhopper--terminal-keys)

;; close the panel when the program in it exits
(defun clodhopper--terminal-exited (process)
  (let ((buffer (process-buffer process)))
    (when (and (buffer-live-p buffer)
               (string-prefix-p "*clodhopper-" (buffer-name buffer)))
      (clodhopper-panel-hide buffer)
      (let ((kill-buffer-query-functions nil))
        (kill-buffer buffer)))))
(add-hook 'eat-exit-hook #'clodhopper--terminal-exited)

(defun clodhopper--terminal (name program)
  "Start PROGRAM in a terminal buffer *NAME*, in the current project."
  (let ((default-directory (clodhopper--project-dir)))
    (eat-make name program)))

(defun clodhopper-terminal-toggle ()
  "Show or hide the terminal panel below the file windows."
  (interactive)
  (clodhopper-panel-toggle
   "*clodhopper-terminal*" 'below 0.3
   (lambda () (clodhopper--terminal "clodhopper-terminal" (clodhopper--shell)))))

(defun clodhopper-claude-code ()
  "Show or hide Claude Code in a panel on the right, in the current project."
  (interactive)
  (unless (executable-find clodhopper-claude-program)
    (user-error "Claude Code isn't installed: see https://claude.com/claude-code"))
  (clodhopper-panel-toggle
   "*clodhopper-claude*" 'right 0.45
   (lambda () (clodhopper--terminal "clodhopper-claude" clodhopper-claude-program))))

(provide 'clodhopper-terminal)

;;; clodhopper-terminal.el ends here
