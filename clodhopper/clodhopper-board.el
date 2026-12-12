;;; clodhopper-board.el --- The Clod Board: Claude, at a glance  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; A sidebar on the right showing what Claude is doing, with buttons:
;;
;; - Sessions: each Claude Code session's state, mode, cost and context
;;   use, its subagents, its task list and the prompts it has scheduled
;;   for itself;
;; - Background: Claude Code's background sessions (`claude --bg',
;;   agent view), with Attach, Logs and Stop;
;; - Activity: files edited and commands run, newest first;
;; - Scheduled: prompts Clodhopper sends at set times (schedule.json);
;; - Todo for Claude: the user's checklist (TODO.md);
;; - Claude setup: skills, MCP servers, hooks, CLAUDE.md, memory, tools.
;;
;; It redraws itself as Claude Code's hooks report (see
;; `clodhopper-session-event'), so it is live without polling.

;;; Code:

(require 'clodhopper-sessions)
(require 'clodhopper-schedule)
(require 'clodhopper-api)
(require 'clodhopper-background)

(defvar clodhopper-board-buffer " *Clod Board*"
  "The Board's buffer (hidden from the buffer list and tabs).")

(defcustom clodhopper-board-width 52
  "The Board's width, in columns.  Drag its edge to resize it."
  :type 'integer
  :group 'clodhopper)

(defface clodhopper-board-heading
  '((t :weight bold :height 1.1 :inherit default))
  "Section headings on the Board."
  :group 'clodhopper)

(defface clodhopper-board-dim
  '((t :inherit shadow))
  "Less important text on the Board."
  :group 'clodhopper)

(define-derived-mode clodhopper-board-mode special-mode "Clod Board"
  "The Clod Board: Claude's sessions, activity, schedule and setup."
  (setq truncate-lines t
        buffer-read-only t
        cursor-type nil)
  (setq-local tab-line-exclude t)
  (when (bound-and-true-p tab-line-mode) (tab-line-mode -1))
  (setq-local revert-buffer-function (lambda (&rest _) (clodhopper-board-refresh)))
  (dolist (mode '(display-line-numbers-mode visual-line-mode diff-hl-mode flycheck-mode))
    (when (and (fboundp mode) (boundp mode) (symbol-value mode))
      (funcall mode -1))))

;;; Drawing

(defun clodhopper-board--button (label action &optional help)
  "Insert a LABEL button running ACTION; commands are called
interactively, so they ask for what they need."
  (insert-text-button label 'action (lambda (_) (if (commandp action)
                                                    (call-interactively action)
                                                  (funcall action)))
                      'follow-link t 'help-echo help 'face 'button))

(defun clodhopper-board--heading (text)
  (insert "\n" (propertize text 'face 'clodhopper-board-heading) "\n"))

(defun clodhopper-board--dim (text)
  (insert (propertize text 'face 'clodhopper-board-dim)))

(defun clodhopper-board--ago (time)
  (let ((secs (float-time (time-subtract nil time))))
    (cond ((< secs 60) "now")
          ((< secs 3600) (format "%dm" (/ secs 60)))
          (t (format-time-string "%H:%M" time)))))

(defun clodhopper-board--state-text (buffer)
  (let ((running (process-live-p (get-buffer-process buffer)))
        (attention (buffer-local-value 'clodhopper--attention buffer))
        (state (buffer-local-value 'clodhopper--state buffer)))
      (cond ((not running) "ended")
          ((eq attention 'waiting) "NEEDS YOU")
          (t (pcase state
               ('working "working")
               ('waiting "needs you")
               ('done "done")
               ('starting "ready")
               ('ended "ended")
               (_ "…"))))))

(defun clodhopper-board--session (buffer)
  "Draw session BUFFER on the Board (the current buffer)."
  (let* ((get (lambda (var) (buffer-local-value var buffer)))
         (attention (funcall get 'clodhopper--attention))
         (info (funcall get 'clodhopper--info))
         (mode (funcall get 'clodhopper--permission-mode))
         (cost (plist-get info :cost))
         (ctx (plist-get info :context)))
    (insert (if attention (propertize "● " 'face 'clodhopper-attention) "  "))
    (clodhopper-board--button (buffer-name buffer) (lambda () (pop-to-buffer buffer))
                              "Show this session")
    (insert "  " (clodhopper-board--state-text buffer))
    (clodhopper-board--dim
     (concat (if mode (concat "  " mode) "")
             (if (numberp cost) (format "  $%.2f" cost) "")
             (if (numberp ctx) (format "  ctx %d%%" ctx) "")))
    (insert "\n    ")
    (clodhopper-board--button "[Show]" (lambda () (pop-to-buffer buffer)))
    (insert " ")
    (clodhopper-board--button "[Stop]" (lambda () (with-current-buffer buffer (vterm-send-escape)))
                              "Interrupt Claude (Esc)")
    (insert " ")
    (clodhopper-board--button "[Send…]"
                              (lambda ()
                                (let ((text (read-string (format "Send to %s: " (buffer-name buffer)))))
                                  (unless (string-empty-p text)
                                    (with-current-buffer buffer
                                      (vterm-send-string text t)
                                      (vterm-send-return)))))
                              "Type a message to this session and send it")
    (insert " ")
    (clodhopper-board--button "[Close]"
                              (lambda ()
                                (when (y-or-n-p (format "Close %s? " (buffer-name buffer)))
                                  (let ((kill-buffer-query-functions nil))
                                    (kill-buffer buffer)))))
    (insert "\n")
    ;; subagents, newest first
    (dolist (agent (seq-take (funcall get 'clodhopper--subagents) 4))
      (clodhopper-board--dim
       (format "    ↳ %s  %s\n" (plist-get (cdr agent) :type) (plist-get (cdr agent) :state))))
    ;; its task list
    (dolist (todo (seq-take (funcall get 'clodhopper--todos) 12))
      (insert "    "
              (pcase (plist-get todo :status)
                ("completed" "☑ ")
                ("in_progress" "▶ ")
                (_ "☐ ")))
      (let ((text (or (plist-get todo :subject) "")))
        (if (equal (plist-get todo :status) "completed")
            (clodhopper-board--dim text)
          (insert text)))
      (insert "\n"))
    ;; prompts it scheduled for itself
    (dolist (cron (seq-take (funcall get 'clodhopper--crons) 4))
      (clodhopper-board--dim
       (format "    ⏰ %s  %s\n" (or (cdr (assq 'schedule cron)) "")
               (or (cdr (assq 'prompt cron)) ""))))))

(defun clodhopper-board--sessions ()
  (clodhopper-board--heading "Sessions")
  (let ((sessions (reverse (clodhopper--buffers 'claude))))
    (if (null sessions)
        (clodhopper-board--dim "  No Claude Code sessions.\n")
      (dolist (buffer sessions)
        (clodhopper-board--session buffer))))
  (insert "  ")
  (clodhopper-board--button "[New Session]" #'clodhopper-new-claude-session)
  (let ((terminals (clodhopper--buffers 'terminal)))
    (dolist (term terminals)
      (insert " ")
      (clodhopper-board--button (format "[%s]" (buffer-name term))
                                (lambda () (pop-to-buffer term)) "Show this terminal")))
  (insert "\n")
  ;; usage limit, from any session's status line
  (let ((limit (seq-max (cons 0 (delq nil (mapcar (lambda (b) (plist-get (buffer-local-value 'clodhopper--info b) :limit_5h))
                                                    (clodhopper--buffers 'claude)))))))
    (when (> limit 0)
      (clodhopper-board--dim (format "  5-hour usage limit: %d%% used\n" limit)))))

;;; Background sessions

(defun clodhopper-board--background ()
  (clodhopper-board--heading "Background")
  (clodhopper-background-fetch)
  (let ((sessions clodhopper-background-sessions))
    (if (null sessions)
        (clodhopper-board--dim "  No background sessions.\n")
      (dolist (entry sessions)
        (let ((status (cdr (assq 'status entry)))
              (dir (cdr (assq 'cwd entry)))
              (started (cdr (assq 'startedAt entry))))
          (let ((attention (alist-get (clodhopper-background-id entry)
                                      clodhopper-background-attention nil nil #'equal)))
            (insert (if attention (propertize "● " 'face 'clodhopper-attention) "  ")
                    (clodhopper-background-name entry))
            (when (eq attention 'waiting) (insert "  NEEDS YOU")))
          (when (stringp status) (insert "  " status))
          (clodhopper-board--dim
           (concat (if (stringp dir)
                       (concat "  " (abbreviate-file-name (directory-file-name dir)))
                     "")
                   (if (numberp started)
                       (concat "  " (clodhopper-board--ago (seconds-to-time (/ started 1000.0))))
                     "")))
          (insert "\n    ")
          (clodhopper-board--button "[Attach]" (lambda () (clodhopper-background-attach entry))
                                    "Open this session in a dock tab")
          (insert " ")
          (clodhopper-board--button "[Logs]" (lambda () (clodhopper-background-logs entry))
                                    "Show its recent output")
          (insert " ")
          (clodhopper-board--button "[Stop]"
                                    (lambda ()
                                      (when (y-or-n-p (format "Stop %s? (its conversation is kept) "
                                                              (clodhopper-background-name entry)))
                                        (clodhopper-background-stop entry)))
                                    "Stop this background session")
          (insert "\n")))))
  (insert "  ")
  (clodhopper-board--button "[New Background…]" #'clodhopper-new-background-session
                            "Start a Claude Code session in the background, from a prompt")
  (insert " ")
  (clodhopper-board--button "[Agent View]" #'clodhopper-agent-view
                            "Claude Code's agent view: start and manage background sessions")
  (insert "\n"))

(defun clodhopper-board--diff-file (file)
  "Show FILE's uncommitted changes as a diff tab."
  (let* ((dir (file-name-directory file))
         (text (with-temp-buffer
                 (let ((default-directory dir))
                   (call-process "git" nil t nil "diff" "--" (file-name-nondirectory file)))
                 (buffer-string))))
    (clodhopper-api-show (list :name (format "Diff: %s" (file-name-nondirectory file))
                               :text (if (string-empty-p text) "No uncommitted changes.\n" text)
                               :mode "diff" :focus t))))

(defun clodhopper-board--activity ()
  (clodhopper-board--heading "Activity")
  (let ((items (seq-take (seq-filter (lambda (i) (buffer-live-p (plist-get i :session)))
                                     clodhopper-activity)
                         14)))
    (if (null items)
        (clodhopper-board--dim "  Nothing yet.\n")
      (dolist (item items)
        (let* ((session (plist-get item :session))
               (file (plist-get item :file))
               (tool (or (plist-get item :tool) "")))
          (clodhopper-board--dim (format "  %-4s " (clodhopper-board--ago (plist-get item :time))))
          (insert (truncate-string-to-width (buffer-name session) 10 nil nil "…") " ")
          (when (plist-get item :failed) (insert (propertize "✗ " 'face 'error)))
          (cond
           (file
            (insert (pcase tool ("Read" "read ") ("Write" "wrote ") (_ "edited "))
                    (file-name-nondirectory file) " ")
            (clodhopper-board--button "[Open]" (lambda () (clodhopper-api-open (list :file file :focus t))))
            (unless (equal tool "Read")
              (insert " ")
              (clodhopper-board--button "[Diff]" (lambda () (clodhopper-board--diff-file file)))))
           ((plist-get item :command)
            (insert "ran " (truncate-string-to-width (plist-get item :command) 30 nil nil "…")))
           (t (insert tool (if (plist-get item :text) (concat ": " (plist-get item :text)) ""))))
          (insert "\n"))))))

(defun clodhopper-board--schedule ()
  (clodhopper-board--heading "Scheduled")
  (let ((items (clodhopper-schedules)))
    (if (null items)
        (clodhopper-board--dim "  Nothing scheduled.\n")
      (dolist (item items)
        (insert "  " (if (clodhopper-schedule-enabled-p item) "" "(off) ")
                (clodhopper-schedule-describe item) "  "
                (or (cdr (assq 'name item)) "") "\n    ")
        (clodhopper-board--dim (truncate-string-to-width (or (cdr (assq 'prompt item)) "") 40 nil nil "…"))
        (insert " ")
        (clodhopper-board--button "[Run Now]" (lambda () (clodhopper-schedule-run item)))
        (insert "\n"))))
  (insert "  ")
  (clodhopper-board--button "[Add…]" #'clodhopper-schedule-add)
  (insert " ")
  (clodhopper-board--button "[Edit]" #'clodhopper-schedule-open)
  (insert "\n"))

(defun clodhopper-board--todo ()
  (clodhopper-board--heading "Todo for Claude")
  (let ((items (clodhopper-todos)))
    (if (null items)
        (clodhopper-board--dim "  Nothing on the list.\n")
      (dolist (item (seq-take items 15))
        (insert "  ")
        (let ((line (plist-get item :line)))
          (clodhopper-board--button (if (plist-get item :done) "☑" "☐")
                                    (lambda () (clodhopper-todo-toggle line))
                                    "Tick or untick"))
        (insert " ")
        (if (plist-get item :done)
            (clodhopper-board--dim (plist-get item :text))
          (insert (plist-get item :text)))
        (insert "\n"))))
  (insert "  ")
  (clodhopper-board--button "[Add…]" #'clodhopper-todo-add)
  (insert " ")
  (clodhopper-board--button "[Edit]" #'clodhopper-todo-open)
  (insert "\n"))

;;; Claude setup

(defun clodhopper-board--skills ()
  "Skills Claude Code can use: (NAME . SKILL.md) from the user and
workspace skill folders."
  (let (skills)
    (dolist (dir (list (expand-file-name "~/.claude/skills")
                       (expand-file-name ".claude/skills" (clodhopper-workspace-dir))))
      (when (file-directory-p dir)
        (dolist (skill (directory-files dir t "\\`[^.]"))
          (let ((file (expand-file-name "SKILL.md" skill)))
            (when (file-exists-p file)
              (push (cons (file-name-nondirectory skill) file) skills))))))
    (sort skills (lambda (a b) (string< (car a) (car b))))))

(defun clodhopper-board--json (file)
  (when (file-readable-p file)
    (condition-case nil
        (let ((json-object-type 'alist) (json-array-type 'list) (json-false nil))
          (json-read-file file))
      (error nil))))

(defun clodhopper-board--mcp-servers ()
  "MCP servers configured for the workspace and for the user: names."
  (let ((project (cdr (assq 'mcpServers (clodhopper-board--json
                                         (expand-file-name ".mcp.json" (clodhopper-workspace-dir))))))
        (user (cdr (assq 'mcpServers (clodhopper-board--json (expand-file-name "~/.claude.json"))))))
    (delete-dups (mapcar (lambda (s) (symbol-name (car s))) (append project user)))))

(defun clodhopper-board--hook-events ()
  (mapcar (lambda (h) (symbol-name (car h)))
          (cdr (assq 'hooks (clodhopper-board--json
                             (expand-file-name ".claude/settings.json" (clodhopper-workspace-dir)))))))

(defun clodhopper-board-check-mcp ()
  "Show `claude mcp list': each MCP server and whether it's connected."
  (interactive)
  (let ((default-directory (clodhopper-workspace-dir))
        (buffer (get-buffer-create "MCP servers")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t)) (erase-buffer) (insert "Checking MCP servers…\n"))
      (setq mousemacs-buffer-area 'editor))
    (display-buffer buffer)
    (make-process :name "claude-mcp-list" :buffer nil
                  :command (list clodhopper-claude-program "mcp" "list")
                  :filter (lambda (_ out)
                            (with-current-buffer buffer
                              (let ((inhibit-read-only t))
                                (goto-char (point-max)) (insert out))))
                  :sentinel #'ignore)))

(defun clodhopper-board--setup ()
  (clodhopper-board--heading "Claude setup")
  (let ((skills (clodhopper-board--skills)))
    (insert (format "  Skills (%d): " (length skills)))
    (dolist (skill skills)
      (clodhopper-board--button (car skill) (lambda () (find-file (cdr skill))) (cdr skill))
      (insert " "))
    (insert "\n"))
  (let ((servers (clodhopper-board--mcp-servers)))
    (insert (format "  MCP servers (%d): %s " (length servers) (string-join servers ", ")))
    (clodhopper-board--button "[Check]" #'clodhopper-board-check-mcp "Run claude mcp list")
    (insert "\n"))
  (let ((events (clodhopper-board--hook-events)))
    (insert (format "  Hooks: %d events " (length events)))
    (clodhopper-board--button "[Settings]"
                              (lambda () (find-file (expand-file-name ".claude/settings.json"
                                                                      (clodhopper-workspace-dir)))))
    (insert "\n"))
  (insert "  ")
  (clodhopper-board--button "[CLAUDE.md]"
                            (lambda () (find-file (expand-file-name "CLAUDE.md" (clodhopper-workspace-dir)))))
  (insert " ")
  (clodhopper-board--button "[Memory]"
                            (lambda ()
                              (let ((dir (expand-file-name
                                          (concat "~/.claude/projects/"
                                                  (replace-regexp-in-string
                                                   "[^a-zA-Z0-9]" "-"
                                                   (directory-file-name (clodhopper-workspace-dir)))
                                                  "/memory"))))
                                (if (file-directory-p dir) (dired dir)
                                  (message "No memory yet")))))
  (insert " ")
  (clodhopper-board--button "[Tools]" #'clodhopper-show-workspace "Claude's Emacs tools")
  (insert "\n"))

;;; Showing and refreshing

(defun clodhopper-board-refresh ()
  "Redraw the Board."
  (interactive)
  (let ((buffer (get-buffer clodhopper-board-buffer)))
    (when buffer
      (with-current-buffer buffer
        (let ((inhibit-read-only t)
              (line (line-number-at-pos))
              (windows (mapcar (lambda (w) (cons w (window-start w)))
                               (get-buffer-window-list buffer nil t))))
          (erase-buffer)
          (insert (propertize " Clod Board " 'face '(:weight bold :height 1.2)) "  ")
          (clodhopper-board--button "[Refresh]" #'clodhopper-board-refresh)
          (insert " ")
          (clodhopper-board--button "[Close]" #'clodhopper-board-hide)
          (insert "\n")
          (dolist (section '(clodhopper-board--sessions clodhopper-board--background
                             clodhopper-board--activity
                             clodhopper-board--schedule clodhopper-board--todo
                             clodhopper-board--setup))
            (condition-case err
                (funcall section)
              (error (insert (format "  (couldn't show this: %s)\n"
                                     (error-message-string err))))))
          (goto-char (point-min))
          (forward-line (1- line))
          (dolist (w windows)
            (when (window-live-p (car w)) (set-window-start (car w) (cdr w)))))))))

(defvar clodhopper-board--timer nil)

(defun clodhopper-board--soon ()
  "Redraw the Board shortly (events come in bursts)."
  (when (get-buffer-window clodhopper-board-buffer t)
    (unless (timerp clodhopper-board--timer)
      (setq clodhopper-board--timer
            (run-at-time 0.3 nil (lambda ()
                                   (setq clodhopper-board--timer nil)
                                   (clodhopper-board-refresh)))))))
(add-hook 'clodhopper-session-change-hook #'clodhopper-board--soon)
(add-hook 'clodhopper-background-change-hook #'clodhopper-board--soon)
(add-hook 'kill-buffer-hook
          (lambda () (when clodhopper--kind (run-at-time 0.1 nil #'clodhopper-board--soon))))

;; times like "3m" go stale: redraw every half minute while it's shown
(defvar clodhopper-board--clock (run-at-time 30 30 #'clodhopper-board--soon))

(defun clodhopper-board-show ()
  "Show the Clod Board in a sidebar on the right."
  (interactive)
  (let ((buffer (get-buffer-create clodhopper-board-buffer)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'clodhopper-board-mode) (clodhopper-board-mode)))
    (clodhopper-board-refresh)
    (display-buffer-in-side-window
     buffer `((side . right) (slot . 0) (window-width . ,clodhopper-board-width)
              (preserve-size . (t . nil))
              (window-parameters . ((no-delete-other-windows . t)))))))

(defun clodhopper-board-hide ()
  "Close the Clod Board."
  (interactive)
  (let ((window (get-buffer-window clodhopper-board-buffer)))
    (when window (delete-window window))))

(defun clodhopper-board-toggle ()
  "Show or hide the Clod Board."
  (interactive)
  (if (get-buffer-window clodhopper-board-buffer) (clodhopper-board-hide) (clodhopper-board-show)))

(provide 'clodhopper-board)

;;; clodhopper-board.el ends here
