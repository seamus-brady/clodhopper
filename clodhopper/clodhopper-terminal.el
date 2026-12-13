;;; clodhopper-terminal.el --- Terminal and Claude Code in the dock  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Claude Code sessions and a terminal, as tabs in the Mousemacs dock
;; (at the bottom, or on the right).  They use vterm, a real terminal emulator (libvterm, as
;; used by Neovim), so full-screen programs like Claude Code draw
;; properly.  vterm compiles a small module the first time it loads,
;; which needs cmake and libtool (on a Mac: brew install cmake libtool).

;;; Code:

(require 'project)
(require 'cl-lib)

(use-package vterm
  :ensure t
  ;; compile vterm's module without asking (asking would stop start-up)
  :init (setq vterm-always-compile-module t))
(require 'vterm)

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
(add-hook 'vterm-mode-hook #'clodhopper--terminal-keys)

;; ...except Ctrl-Tab, which still moves between tabs
(define-key vterm-mode-map [C-tab] #'tab-line-switch-to-next-tab)
(define-key vterm-mode-map [C-S-tab] #'tab-line-switch-to-prev-tab)
(define-key vterm-mode-map [C-S-iso-lefttab] #'tab-line-switch-to-prev-tab)

;; Paste (Ctrl-V, Cmd-V, Edit > Paste) sends the text to the program
;; in a terminal, rather than into the terminal's screen.  These all
;; run `cua-paste', which takes priority over the terminal's own keys.
(defun clodhopper--terminal-paste (paste &rest args)
  (if (derived-mode-p 'vterm-mode)
      (call-interactively #'vterm-yank)
    (apply paste args)))
(advice-add 'cua-paste :around #'clodhopper--terminal-paste)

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

(defvar-local clodhopper--started nil
  "When the program in this terminal started.")

(defvar-local clodhopper--id nil
  "This terminal's id, given to its program as CLODHOPPER_SESSION, so
`clod hook' (run by Claude Code's hooks) can say which tab it is.")
(put 'clodhopper--id 'permanent-local t)

(defvar clodhopper--next-id 0)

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
  (when (derived-mode-p 'vterm-mode)
    (dolist (mode clodhopper--not-in-terminals)
      (when (and (boundp mode) (symbol-value mode))
        (funcall mode -1)))
    (setq-local truncate-lines t)))
;; late, after Mousemacs's global modes have turned on
(add-hook 'after-change-major-mode-hook #'clodhopper--terminal-display 90)

;; No cursor flash (beacon) in terminals.  The program moves the
;; cursor all the time, so the flash never stopped: Emacs redrew over
;; 100 times a second, and on macOS a toolbar click during a redraw
;; could freeze Emacs.
(with-eval-after-load 'beacon
  (add-to-list 'beacon-dont-blink-major-modes 'vterm-mode))

;; When the program in a terminal exits, vterm closes its tab (and the
;; dock closes if it was the last one)
(setq vterm-kill-buffer-on-exit t)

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

(defcustom clodhopper-load-claude-tools t
  "Non-nil to load Claude's Emacs tools (workspace/emacs/) at start-up.
Starting Emacs with CLODHOPPER_NO_TOOLS=1 in the environment skips
them too, e.g. if one of them breaks start-up."
  :type 'boolean
  :group 'clodhopper)

(defun clodhopper-toggle-claude-tools ()
  "Turn loading Claude's Emacs tools at start-up on or off (saved)."
  (interactive)
  (customize-save-variable 'clodhopper-load-claude-tools
                           (not clodhopper-load-claude-tools))
  (message "Claude's tools %s load at start-up"
           (if clodhopper-load-claude-tools "will" "won't")))

(defun clodhopper-load-tools (&optional at-startup)
  "Load Claude's Emacs tools, the .el files in `clodhopper-tools-dir'.
A tool that fails to load is reported and skipped.  AT-STARTUP means
honour `clodhopper-load-claude-tools' and CLODHOPPER_NO_TOOLS."
  (interactive)
  (let ((dir (clodhopper-tools-dir)))
   (when (or (not at-startup)
             (and clodhopper-load-claude-tools
                  (not (member (getenv "CLODHOPPER_NO_TOOLS") '("1" "t" "yes")))))
    (when (file-directory-p dir)
      (dolist (file (directory-files dir t "\\.el\\'"))
        (condition-case err
            (load file nil t)
          (error
           (display-warning 'clodhopper
                            (format "Claude's tool %s didn't load: %s"
                                    (file-name-nondirectory file)
                                    (error-message-string err))))))))))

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

(defvar clodhopper-bin-dir
  (expand-file-name "../bin/" (file-name-directory (or load-file-name buffer-file-name)))
  "Clodhopper's commands, such as `clod', put on terminals' PATH.")

(defun clodhopper--emacsclient ()
  "The emacsclient that came with this Emacs, or nil."
  (seq-find #'file-executable-p
            (list (expand-file-name "bin/emacsclient" invocation-directory)
                  (expand-file-name "emacsclient" invocation-directory))))

(defun clodhopper--ensure-server ()
  "Make sure this Emacs runs a server for `clod' to reach.  If another
Emacs already has the usual one, start one with a name of its own."
  (require 'server)
  (unless (bound-and-true-p server-process)
    (when (server-running-p)
      (setq server-name (format "clodhopper-%d" (emacs-pid))))
    (server-start)))

(defun clodhopper--terminal-environment ()
  "The environment for terminals: Clodhopper's commands on the PATH,
and the address of this Emacs, so `clod' (and emacsclient) reach it."
  (clodhopper--ensure-server)
  (let ((env (copy-sequence process-environment))
        (client (clodhopper--emacsclient)))
    (setq env (cons (concat "PATH=" clodhopper-bin-dir path-separator (getenv "PATH")) env))
    (when (bound-and-true-p server-process)
      (setq env (cons (concat "EMACS_SOCKET_NAME="
                              (expand-file-name server-name server-socket-dir))
                      env)))
    (when client
      (setq env (cons (concat "CLODHOPPER_EMACSCLIENT=" client) env)))
    ;; Claude Code's editor connection (clodhopper-ide.el)
    (when (fboundp 'clodhopper-ide-environment)
      (setq env (append (clodhopper-ide-environment) env)))
    (cons "CLODHOPPER=1" env)))

(defun clodhopper--terminal (kind name program &optional dir)
  "Start PROGRAM in a terminal of KIND called NAME, in DIR.
DIR defaults to the current project."
  (let* ((dir (or dir (clodhopper--project-dir)))
         (id (format "%d-%d" (emacs-pid) (cl-incf clodhopper--next-id)))
         (vterm-shell program)
         (process-environment (cons (concat "CLODHOPPER_SESSION=" id)
                                    (clodhopper--terminal-environment)))
         (buffer (generate-new-buffer name)))
    (with-current-buffer buffer
      (setq default-directory (file-name-as-directory dir))
      (vterm-mode)
      (setq clodhopper--kind kind
            clodhopper--id id
            clodhopper--started (float-time)
            ;; terminals live in the dock
            mousemacs-buffer-area 'dock))
    buffer))

(defun clodhopper--hide (buffer)
  "Hide BUFFER.  In the dock, show the dock's last tab of another kind
(output, a terminal...), or close the dock if there is none.  In an
editor window, show another tab there."
  (let ((kind (buffer-local-value 'clodhopper--kind buffer)))
    (dolist (window (get-buffer-window-list buffer nil t))
      (if (eq window (mousemacs-dock-window))
          (let ((other (seq-find (lambda (b) (not (eq (buffer-local-value 'clodhopper--kind b) kind)))
                                 (mousemacs--dock-buffers))))
            (if other
                (set-window-buffer window other)
              (mousemacs-dock-hide)))
        (switch-to-prev-buffer window)))))

(defun clodhopper--toggle (kind make)
  "Hide the terminal of KIND on screen, or show the last one used.
If there is none, start one with MAKE."
  (let ((visible (clodhopper--visible kind)))
    (if visible
        (clodhopper--hide visible)
      (pop-to-buffer (or (car (clodhopper--buffers kind)) (funcall make))))))

(defun clodhopper--make-terminal ()
  (clodhopper--terminal 'terminal clodhopper-terminal-buffer (clodhopper--shell)))

(defun clodhopper-terminal-toggle ()
  "Show or hide the terminal, in the dock."
  (interactive)
  (clodhopper--toggle 'terminal #'clodhopper--make-terminal))

(defun clodhopper--check-claude ()
  (unless (executable-find clodhopper-claude-program)
    (user-error "Claude Code isn't installed: see https://claude.com/claude-code")))

(defvar clodhopper-permission-modes
  '("acceptEdits" "auto" "bypassPermissions" "manual" "dontAsk" "plan")
  "Claude Code's permission modes (claude --permission-mode).")

(defun clodhopper--claude-command (&optional name mode resume)
  "The command line starting Claude Code: named NAME (its display name,
as in the tab), in permission MODE, resuming session id RESUME."
  (when (and mode (not (member mode clodhopper-permission-modes)))
    (error "Permission mode must be one of %s, not %S"
           (string-join clodhopper-permission-modes ", ") mode))
  (mapconcat #'identity
             (delq nil (list clodhopper-claude-program
                             (and resume (concat "--resume " (shell-quote-argument resume)))
                             (and name (concat "--name " (shell-quote-argument name)))
                             (and mode (concat "--permission-mode " mode))))
             " "))

(defvar-local clodhopper--permission-mode nil
  "The session's permission mode, as started or as its hooks report it.")
(put 'clodhopper--permission-mode 'permanent-local t)

(defcustom clodhopper-claude-permission-mode "auto"
  "The permission mode for Claude Code sessions Clodhopper starts (see
`clodhopper-permission-modes'); nil for Claude Code's own default,
which asks before each edit and command.  Auto mode lets a session
work without stopping to ask, with Claude Code's safety check
reviewing each action.  `clod claude --mode', or the mode of the
session running it, takes precedence.  Shift+Tab in a session changes
its mode."
  :type '(choice (const :tag "Claude Code's default" nil)
                 (const "auto") (const "acceptEdits") (const "plan")
                 (const "manual") (const "dontAsk") (const "bypassPermissions"))
  :group 'clodhopper)

(defvar-local clodhopper--claude-name nil
  "The name Claude Code has for the session in this tab.  When the tab
is renamed, Clodhopper tells Claude Code (see `clodhopper--sync-name').")
(put 'clodhopper--claude-name 'permanent-local t)

(defun clodhopper--make-claude (&optional name mode)
  "Start a Claude Code session in a new dock tab, called NAME (or
`clodhopper-claude-buffer', made unique), in permission MODE (or
`clodhopper-claude-permission-mode').  Claude Code gets the tab's name
too, so agent view and the tab agree."
  (let ((mode (or mode clodhopper-claude-permission-mode))
        (name (generate-new-buffer-name (or name clodhopper-claude-buffer))))
    (with-current-buffer
        (clodhopper--terminal 'claude name
                              (clodhopper--claude-command name mode)
                              (clodhopper--claude-dir))
      (setq clodhopper--claude-name name)
      (when mode (setq clodhopper--permission-mode mode))
      (current-buffer))))

(defun clodhopper-claude-code ()
  "Show or hide Claude Code, in the dock, with the last session used.
Claude Code starts in Claude's workspace (see `clodhopper-clod-dir')."
  (interactive)
  (clodhopper--check-claude)
  (clodhopper--toggle 'claude #'clodhopper--make-claude))

(defun clodhopper-new-claude-session ()
  "Start another Claude Code session, in its own tab.
Rename the tab (right-click it) to name the session."
  (interactive)
  (clodhopper--check-claude)
  (pop-to-buffer (clodhopper--make-claude)))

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

(defvar-local clodhopper--last-change nil
  "(TICK . TIME): when the terminal's screen last changed.")

(defun clodhopper--ready-p (buffer)
  "Non-nil if the program in terminal BUFFER is ready for a paste.
A program that has just started is ready once its screen has
settled (unchanged for a second); one that has been running a while
is ready straight away, even while busy (Claude Code takes typing
while it works).  Either way not while Claude Code is asking whether
to trust the folder, which it does the first time in a folder."
  (with-current-buffer buffer
    (let ((tick (buffer-modified-tick)))
      (unless (eql (car clodhopper--last-change) tick)
        (setq clodhopper--last-change (cons tick (float-time))))
      (and (> (buffer-size) 0)
           (or (> (- (float-time) (or clodhopper--started 0)) 15)
               (> (- (float-time) (cdr clodhopper--last-change)) 1.0))
           (not (clodhopper--on-screen-p "trust this folder"))))))

(defun clodhopper--on-screen-p (text)
  "Non-nil if TEXT is on the terminal's screen now: its last screenful,
not the scrollback above it."
  (let* ((window (get-buffer-window (current-buffer) t))
         (rows (if window (window-body-height window) 50)))
    (save-excursion
      (goto-char (point-max))
      (forward-line (- rows))
      (search-forward text nil t))))

(defvar-local clodhopper--pending nil
  "Input waiting for the program to be ready: `waiting', then nil once
sent, or `failed' if it never was.")

(defun clodhopper--when-ready (buffer function tries)
  "Call FUNCTION in terminal BUFFER once its program is ready for input.
Check up to TRIES more times (5 a second).  Meanwhile the buffer's
`clodhopper--pending' is `waiting'; then nil, or `failed' if the
program never was ready."
  (when (buffer-live-p buffer)
    (with-current-buffer buffer (setq clodhopper--pending 'waiting))
    (cond
     ((not (process-live-p (get-buffer-process buffer)))
      (with-current-buffer buffer (setq clodhopper--pending 'failed)))
     ((clodhopper--ready-p buffer)
      (with-current-buffer buffer
        (funcall function)
        (setq clodhopper--pending nil))
      t)
     ((> tries 0)
      (run-at-time 0.2 nil #'clodhopper--when-ready buffer function (1- tries)))
     (t (with-current-buffer buffer (setq clodhopper--pending 'failed))))))

(defun clodhopper--paste (buffer text tries &optional submit)
  "Paste TEXT into the terminal in BUFFER once the program is ready.
Check up to TRIES more times; then copy TEXT so it can be pasted by hand.
With SUBMIT, press Return after it, to send it to Claude."
  (when (and (buffer-live-p buffer)
             (process-live-p (get-buffer-process buffer)))
    (cond
     ((clodhopper--ready-p buffer)
      (with-current-buffer buffer
        (vterm-send-string text t)
        (when submit
          ;; a moment for the paste to land, so Return sends it
          (run-at-time 0.3 nil #'clodhopper--press-return buffer))))
     ((> tries 0)
      (run-at-time 0.2 nil #'clodhopper--paste buffer text (1- tries) submit))
     (t
      (kill-new text)
      (message "Claude Code isn't ready: the selection is copied, paste it with Edit > Paste")))))

(defun clodhopper--press-return (buffer)
  "Press Return in the terminal in BUFFER."
  (when (and (buffer-live-p buffer)
             (process-live-p (get-buffer-process buffer)))
    (with-current-buffer buffer (vterm-send-return))))

(defun clodhopper--send-selection (&optional question)
  "Paste the selection into Claude Code: the session on screen, or else
the last one used, or else a new one.  With QUESTION, put it first and
send the lot to Claude; without, wait for the user to type their own."
  (unless (use-region-p) (user-error "Select some text first"))
  (clodhopper--check-claude)
  (let* ((text (concat (when question (concat question "\n\n"))
                       (clodhopper--selection-for-claude)))
         (existing (or (clodhopper--visible 'claude)
                       (car (clodhopper--buffers 'claude))))
         (buffer (or existing (clodhopper--make-claude))))
    (deactivate-mark)
    (pop-to-buffer buffer)
    ;; a new Claude Code takes a few seconds to start
    (unless (clodhopper--ready-p buffer)
      (message "Waiting for Claude Code to be ready..."))
    (clodhopper--paste buffer text clodhopper--claude-start-checks
                       (and question t))))

(defun clodhopper-send-to-claude ()
  "Paste the selected text into Claude Code, to ask about it there.
It goes to the Claude Code session on screen, or else the last one
used, or else a new one.  Nothing is sent to Claude until you type
your question and press Return in Claude Code."
  (interactive)
  (clodhopper--send-selection))

;;; Ask the Clod: ready-made questions about the selection

(defun clodhopper-ask-explain ()
  "Ask Claude Code to explain the selected text."
  (interactive)
  (clodhopper--send-selection
   "Explain what this does, in plain words. Don't change anything."))

(defun clodhopper-ask-whats-wrong ()
  "Ask Claude Code what's wrong with the selected text."
  (interactive)
  (clodhopper--send-selection
   "Is anything wrong with this? Look for bugs and problems, and say what you find. Don't change anything yet."))

(defun clodhopper-ask-fix ()
  "Ask Claude Code to fix the problems in the selected text."
  (interactive)
  (clodhopper--send-selection
   "Find the problems in this and fix them in the file. Say what you changed."))

(defun clodhopper-ask-tidy ()
  "Ask Claude Code to tidy up the selected text."
  (interactive)
  (clodhopper--send-selection
   "Tidy this up in the file: make it clearer and simpler without changing what it does."))

(defun clodhopper-ask-tests ()
  "Ask Claude Code to write tests for the selected text."
  (interactive)
  (clodhopper--send-selection
   "Write tests for this, next to the project's other tests if it has any."))

(defvar clodhopper-ask-menu
  '("Ask the Clod"
    ["Explain This" clodhopper-ask-explain :active (use-region-p)]
    ["What's Wrong With This?" clodhopper-ask-whats-wrong :active (use-region-p)]
    ["Fix This" clodhopper-ask-fix :active (use-region-p)]
    ["Tidy This Up" clodhopper-ask-tidy :active (use-region-p)]
    ["Write Tests for This" clodhopper-ask-tests :active (use-region-p)]
    "--"
    ["Ask My Own Question..." clodhopper-send-to-claude :active (use-region-p)
     :help "Paste the selection into Claude Code and type your question there"]
    ["Paste Image to Claude" clodhopper-paste-image])
  "The Ask the Clod submenu, in the Clod menu and the right-click menu.
Select some text first: the questions are about it.")

;;; Interrupting and closing sessions

(defun clodhopper--current-session ()
  "The Claude Code session on screen, or else the last one used."
  (or (clodhopper--visible 'claude) (car (clodhopper--buffers 'claude))))

(defun clodhopper-interrupt-claude ()
  "Interrupt Claude Code (like pressing Esc in it)."
  (interactive)
  (let ((buffer (or (clodhopper--current-session)
                    (user-error "No Claude Code session"))))
    (with-current-buffer buffer (vterm-send-escape))))

(defun clodhopper-close-claude-session ()
  "Close the Claude Code session on screen (or the last one used).
The conversation is kept by Claude Code: `claude --resume' finds it."
  (interactive)
  (let ((buffer (or (clodhopper--current-session)
                    (user-error "No Claude Code session"))))
    (when (y-or-n-p (format "Close the Claude Code session %s? " (buffer-name buffer)))
      (let ((kill-buffer-query-functions nil))
        (kill-buffer buffer)))))

(provide 'clodhopper-terminal)

;;; clodhopper-terminal.el ends here
