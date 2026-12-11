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

;; Paste (Ctrl-V, Cmd-V, Edit > Paste) sends the text to the program
;; in a terminal, rather than into the terminal's screen.  These all
;; run `cua-paste', which takes priority over the terminal's own keys.
(defun clodhopper--terminal-paste (paste &rest args)
  (if (and (derived-mode-p 'eat-mode)
           (or eat--semi-char-mode eat--char-mode))
      (call-interactively #'eat-yank)
    (apply paste args)))
(advice-add 'cua-paste :around #'clodhopper--terminal-paste)

;; The mouse stays with Emacs: drag to select and copy, right-click
;; for the menu, the wheel scrolls back through the output.  (Claude
;; Code asks for every mouse event, which took all of these away, and
;; made Emacs redraw on every mouse movement.)
(setq eat-enable-mouse nil)

(defcustom clodhopper-terminal-buffer "Terminal"
  "Name for new terminal tabs."
  :type 'string
  :group 'clodhopper)

(defcustom clodhopper-claude-buffer "Claude Code"
  "Name for new Claude Code tabs.  Rename a tab to name its session."
  :type 'string
  :group 'clodhopper)

;; Terminals are found by this mark, not by name, so their tabs can be
;; renamed freely.
(defvar-local clodhopper--kind nil
  "In terminals Clodhopper started: `claude' or `terminal'.")
(put 'clodhopper--kind 'permanent-local t)

(defun clodhopper--buffers (kind)
  "Live terminal buffers of KIND, most recently used first."
  (seq-filter (lambda (b) (eq (buffer-local-value 'clodhopper--kind b) kind))
              (buffer-list)))

(defun clodhopper--visible (kind)
  "A terminal buffer of KIND showing in a window, or nil."
  (seq-find #'get-buffer-window (clodhopper--buffers kind)))

;; Terminals show the program's screen as it draws it: no word wrap
;; (which jumbled Claude Code's full-width lines), no line numbers,
;; and none of the file-editing helpers, which only slow it down.
;; Mousemacs turns these on everywhere, so turn them off afterwards.
(defvar clodhopper--not-in-terminals
  '(display-line-numbers-mode visual-line-mode flycheck-mode company-mode
    undo-tree-mode eldoc-mode diff-hl-mode)
  "Modes turned off in terminals.")

(defun clodhopper--terminal-display ()
  (when (derived-mode-p 'eat-mode)
    (dolist (mode clodhopper--not-in-terminals)
      (when (and (boundp mode) (symbol-value mode))
        (funcall mode -1)))
    (setq-local truncate-lines t)
    (setq buffer-undo-list t)))
;; late, after Mousemacs's global modes have turned on
(add-hook 'after-change-major-mode-hook #'clodhopper--terminal-display 90)

;; No cursor flash (beacon) in terminals.  The program moves the
;; cursor all the time, so the flash never stopped: Emacs redrew over
;; 100 times a second, and on macOS a toolbar click during a redraw
;; could freeze Emacs.
(with-eval-after-load 'beacon
  (add-to-list 'beacon-dont-blink-major-modes 'eat-mode))

;; close the panel when the program in it exits
(defun clodhopper--terminal-exited (process)
  (let ((buffer (process-buffer process)))
    (when (and (buffer-live-p buffer)
               (buffer-local-value 'clodhopper--kind buffer))
      (clodhopper-panel-hide buffer)
      (let ((kill-buffer-query-functions nil))
        (kill-buffer buffer)))))
(add-hook 'eat-exit-hook #'clodhopper--terminal-exited)

;;; The Clod folder: Claude's workspace and bench

(defcustom clodhopper-clod-dir "~/Clod/"
  "Claude's folder.  It holds two folders:
workspace/  where Claude Code starts: its rules (CLAUDE.md), notes
            and plans, kept in a git repo
bench/      Claude's clones of the repos it works on"
  :type 'directory
  :group 'clodhopper)

(defun clodhopper-workspace-dir ()
  (file-name-as-directory (expand-file-name "workspace" clodhopper-clod-dir)))

(defun clodhopper-bench-dir ()
  (file-name-as-directory (expand-file-name "bench" clodhopper-clod-dir)))

(defun clodhopper-tools-dir ()
  "Where Claude keeps the Emacs tools it makes: workspace/emacs/."
  (file-name-as-directory (expand-file-name "emacs" (clodhopper-workspace-dir))))

(defun clodhopper-load-tools ()
  "Load Claude's Emacs tools, the .el files in `clodhopper-tools-dir'.
A tool that fails to load is reported and skipped."
  (interactive)
  (let ((dir (clodhopper-tools-dir)))
    (when (file-directory-p dir)
      (dolist (file (directory-files dir t "\\.el\\'"))
        (condition-case err
            (load file nil t)
          (error
           (display-warning 'clodhopper
                            (format "Claude's tool %s didn't load: %s"
                                    (file-name-nondirectory file)
                                    (error-message-string err)))))))))

(defun clodhopper--claude-dir ()
  "Where Claude Code starts: the workspace, or the current project
if there is no workspace."
  (if (file-directory-p (clodhopper-workspace-dir))
      (clodhopper-workspace-dir)
    (clodhopper--project-dir)))

(defun clodhopper--show-folder (dir)
  (unless (file-directory-p dir)
    (user-error "%s doesn't exist" (abbreviate-file-name dir)))
  (neotree-dir dir))

(defun clodhopper-show-bench ()
  "Show Claude's bench, its clones of the repos it works on, in the file explorer."
  (interactive)
  (clodhopper--show-folder (clodhopper-bench-dir)))

(defun clodhopper-show-workspace ()
  "Show Claude's workspace, its rules, notes and plans, in the file explorer."
  (interactive)
  (clodhopper--show-folder (clodhopper-workspace-dir)))

;;; Terminals

(defun clodhopper--terminal (kind name program &optional dir)
  "Start PROGRAM in a terminal of KIND called NAME, in DIR.
DIR defaults to the current project."
  (let* ((default-directory (or dir (clodhopper--project-dir)))
         (buffer (eat-make name program)))
    (with-current-buffer buffer
      (setq clodhopper--kind kind)
      ;; no *stars*, so it always has a tab, like a file
      (rename-buffer name t))
    buffer))

(defun clodhopper--panel-toggle (kind direction size make)
  "Hide the visible terminal of KIND, or show the last one used.
If there is none, start one with MAKE."
  (let ((visible (clodhopper--visible kind)))
    (if visible
        (clodhopper-panel-hide visible)
      (clodhopper-panel-show (or (car (clodhopper--buffers kind)) (funcall make))
                             direction size))))

(defun clodhopper--make-terminal ()
  (clodhopper--terminal 'terminal clodhopper-terminal-buffer (clodhopper--shell)))

(defun clodhopper-terminal-toggle ()
  "Show or hide the terminal panel below the file windows."
  (interactive)
  (clodhopper--panel-toggle 'terminal 'below 0.3 #'clodhopper--make-terminal))

(defun clodhopper--check-claude ()
  (unless (executable-find clodhopper-claude-program)
    (user-error "Claude Code isn't installed: see https://claude.com/claude-code")))

(defun clodhopper--make-claude ()
  (clodhopper--terminal 'claude clodhopper-claude-buffer clodhopper-claude-program
                        (clodhopper--claude-dir)))

(defun clodhopper--show-claude (buffer)
  "Show Claude Code BUFFER: in the Claude panel if one is showing,
so sessions share it as tabs, or in a new panel on the right."
  (let* ((visible (clodhopper--visible 'claude))
         (window (and visible (get-buffer-window visible))))
    (if window
        (clodhopper-panel-switch window buffer)
      (clodhopper-panel-show buffer 'right 0.45))))

(defun clodhopper-claude-code ()
  "Show or hide the Claude Code panel, with the last session used.
Claude Code starts in Claude's workspace (see `clodhopper-clod-dir')."
  (interactive)
  (clodhopper--check-claude)
  (clodhopper--panel-toggle 'claude 'right 0.45 #'clodhopper--make-claude))

(defun clodhopper-new-claude-session ()
  "Start another Claude Code session, in its own tab.
Rename the tab (right-click it) to name the session."
  (interactive)
  (clodhopper--check-claude)
  (clodhopper--show-claude (clodhopper--make-claude)))

;;; Send to Claude Code

(defvar clodhopper--claude-start-checks 300
  "How many times (5 a second) to check if a new Claude Code is ready.")

(defun clodhopper--selection-for-claude ()
  "The selected text, quoted, with the file and lines it came from."
  (let* ((start (region-beginning))
         (end (region-end))
         (text (buffer-substring-no-properties start end))
         (file (buffer-file-name)))
    (concat
     (when file
       ;; the full path: Claude Code runs in its workspace, not here
       (format "From %s, lines %d-%d:\n"
               (abbreviate-file-name file)
               (line-number-at-pos start)
               (line-number-at-pos (if (and (> end start)
                                            (eq (char-before end) ?\n))
                                       (1- end)
                                     end))))
     "```\n" text (if (string-suffix-p "\n" text) "" "\n") "```\n")))

(defun clodhopper--ready-p (buffer)
  "Non-nil if the program in terminal BUFFER is ready for a paste.
Claude Code turns on bracketed paste when it starts, but the first
time in a folder it asks whether to trust it before taking input."
  (and (eat--t-term-bracketed-yank (buffer-local-value 'eat-terminal buffer))
       (with-current-buffer buffer
         (not (save-excursion
                (goto-char (point-min))
                (search-forward "trust this folder" nil t))))))

(defun clodhopper--paste (buffer text tries)
  "Paste TEXT into the terminal in BUFFER once the program is ready.
Check up to TRIES more times; then copy TEXT so it can be pasted by hand."
  (when (and (buffer-live-p buffer)
             (process-live-p (get-buffer-process buffer)))
    (cond
     ((clodhopper--ready-p buffer)
      (eat-term-send-string-as-yank (buffer-local-value 'eat-terminal buffer)
                                    (list text)))
     ((> tries 0)
      (run-at-time 0.2 nil #'clodhopper--paste buffer text (1- tries)))
     (t
      (kill-new text)
      (message "Claude Code isn't ready: the selection is copied, paste it with Edit > Paste")))))

(defun clodhopper-send-to-claude ()
  "Paste the selected text into Claude Code, to ask about it there.
It goes to the Claude Code session on screen, or else the last one
used, or else a new one.  Nothing is sent to Claude until you type
your question and press Return in the panel."
  (interactive)
  (unless (use-region-p) (user-error "Select some text first"))
  (clodhopper--check-claude)
  (let* ((text (clodhopper--selection-for-claude))
         (existing (or (clodhopper--visible 'claude)
                       (car (clodhopper--buffers 'claude))))
         (buffer (or existing (clodhopper--make-claude))))
    (deactivate-mark)
    (clodhopper--show-claude buffer)
    ;; a new Claude Code takes a few seconds to start
    (clodhopper--paste buffer text (if existing 0 clodhopper--claude-start-checks))))

(provide 'clodhopper-terminal)

;;; clodhopper-terminal.el ends here
