;;; clodhopper-terminal.el --- Terminal and Claude Code panels  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; A terminal panel at the bottom of the frame, and a Claude Code panel
;; on the right.  Both use eat, a terminal written in Emacs Lisp (no
;; compiling needed), so full-screen programs like Claude Code work.

;;; Code:

(require 'project)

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

(defun clodhopper--toggle-panel (buffer-name side size start)
  "Hide the panel showing BUFFER-NAME, or show it on SIDE.
SIZE is the window height or width.  START is called to make the
buffer when it has no running terminal; it must return the buffer."
  (let ((window (get-buffer-window buffer-name)))
    (if window
        (delete-window window)
      (let* ((buffer (get-buffer buffer-name))
             (buffer (if (and buffer (get-buffer-process buffer))
                         buffer
                       (funcall start))))
        (select-window
         (display-buffer-in-side-window
          buffer `((side . ,side)
                   (,(if (memq side '(left right)) 'window-width 'window-height)
                    . ,size))))))))

(defun clodhopper-terminal-toggle ()
  "Show or hide the terminal panel at the bottom of the frame."
  (interactive)
  (clodhopper--toggle-panel
   "*clodhopper-terminal*" 'bottom 0.3
   (lambda ()
     (let ((default-directory (clodhopper--project-dir)))
       (eat-make "clodhopper-terminal" (clodhopper--shell))))))

(defun clodhopper-claude-code ()
  "Show or hide Claude Code in a panel on the right, in the current project."
  (interactive)
  (unless (executable-find clodhopper-claude-program)
    (user-error "Claude Code isn't installed: see https://claude.com/claude-code"))
  (clodhopper--toggle-panel
   "*clodhopper-claude*" 'right 0.45
   (lambda ()
     (let ((default-directory (clodhopper--project-dir)))
       (eat-make "clodhopper-claude" clodhopper-claude-program)))))

(provide 'clodhopper-terminal)

;;; clodhopper-terminal.el ends here
