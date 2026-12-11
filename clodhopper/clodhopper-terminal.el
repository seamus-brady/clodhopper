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

;; ...except Ctrl-Tab, which still moves between tabs
(dolist (map (list eat-semi-char-mode-map eat-char-mode-map))
  (define-key map [C-tab] #'tab-line-switch-to-next-tab)
  (define-key map [C-S-tab] #'tab-line-switch-to-prev-tab)
  (define-key map [C-S-iso-lefttab] #'tab-line-switch-to-prev-tab))

(defcustom clodhopper-terminal-buffer "Terminal"
  "Name of the terminal buffer (and its tab)."
  :type 'string
  :group 'clodhopper)

(defcustom clodhopper-claude-buffer "Claude Code"
  "Name of the Claude Code buffer (and its tab)."
  :type 'string
  :group 'clodhopper)

(defvar-local clodhopper--terminal-p nil
  "Non-nil in terminal buffers that Clodhopper started.")

;; close the panel when the program in it exits
(defun clodhopper--terminal-exited (process)
  (let ((buffer (process-buffer process)))
    (when (and (buffer-live-p buffer)
               (buffer-local-value 'clodhopper--terminal-p buffer))
      (clodhopper-panel-hide buffer)
      (let ((kill-buffer-query-functions nil))
        (kill-buffer buffer)))))
(add-hook 'eat-exit-hook #'clodhopper--terminal-exited)

(defun clodhopper--terminal (name program)
  "Start PROGRAM in a terminal buffer called NAME, in the current project."
  (let* ((default-directory (clodhopper--project-dir))
         (buffer (eat-make name program)))
    (with-current-buffer buffer
      (setq clodhopper--terminal-p t)
      ;; no *stars*, so it always has a tab, like a file
      (rename-buffer name t))
    buffer))

(defun clodhopper-terminal-toggle ()
  "Show or hide the terminal panel below the file windows."
  (interactive)
  (clodhopper-panel-toggle
   clodhopper-terminal-buffer 'below 0.3
   (lambda () (clodhopper--terminal clodhopper-terminal-buffer (clodhopper--shell)))))

(defun clodhopper-claude-code ()
  "Show or hide Claude Code in a panel on the right, in the current project."
  (interactive)
  (unless (executable-find clodhopper-claude-program)
    (user-error "Claude Code isn't installed: see https://claude.com/claude-code"))
  (clodhopper-panel-toggle
   clodhopper-claude-buffer 'right 0.45
   (lambda () (clodhopper--terminal clodhopper-claude-buffer clodhopper-claude-program))))

(provide 'clodhopper-terminal)

;;; clodhopper-terminal.el ends here
