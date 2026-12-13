;;; clodhopper-sessions.el --- Keeping track of Claude Code sessions  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Claude Code runs a command at moments in a session (its "hooks"):
;; when the session starts, when a prompt is sent, when it needs you
;; (a permission question, or waiting for input) and when it has
;; finished.  The workspace's settings make each run `clod hook EVENT',
;; which calls `clodhopper-session-event' here.  With that:
;;
;; - a session's tab gets a marker (●) when it needs you or has
;;   finished while you're looking elsewhere, until you look at it;
;; - Clodhopper knows each tab's Claude Code session id, and remembers
;;   the open sessions, so the next start reopens them (`claude
;;   --resume'), with their tab names, unless one is already running
;;   elsewhere (another Emacs, a terminal, the background);
;; - Claude Code knows each session by its tab's name: renaming the tab
;;   renames the session (`/rename'), once its prompt is empty.
;;
;; Also here: Paste Image to Claude.

;;; Code:

(require 'clodhopper-terminal)

;;; Tab markers

(defvar-local clodhopper--attention nil
  "Why this session wants the user: `waiting' (a question, or input) or
`done' (finished).  nil once they have looked.")

(defvar-local clodhopper--claude-id nil
  "Claude Code's id for the session in this tab, for `claude --resume'.")
(put 'clodhopper--claude-id 'permanent-local t)

(defvar-local clodhopper--state nil
  "What the session is doing, from its hooks: `starting', `working',
`waiting' (needs the user) or `done' (finished its turn).")

(defvar-local clodhopper--last-event nil
  "When the session's last hook event came (`float-time'), status line
apart.")

(defvar-local clodhopper--turns 0
  "How many turns the session has finished (or stopped to ask), so
`clod --wait' can tell when the next one is over.")

(defvar-local clodhopper--resumable nil
  "Non-nil once the session has had a prompt: Claude Code only keeps
(and so can only resume) sessions with a conversation.")
(put 'clodhopper--resumable 'permanent-local t)

(defface clodhopper-attention
  '((t :inherit warning :weight bold))
  "The marker on a tab whose Claude Code session wants you."
  :group 'clodhopper)

(defun clodhopper--find-session (id)
  "The terminal buffer whose id is ID, or nil."
  (and id (seq-find (lambda (b) (equal (buffer-local-value 'clodhopper--id b) id))
                    (buffer-list))))

(defun clodhopper--looking-at-p (buffer)
  "Non-nil if the user is looking at BUFFER: it's in the selected window."
  (eq buffer (window-buffer (selected-window))))

(defvar-local clodhopper--info nil
  "What the status line last said: a plist of :model, :cost (USD),
:context (percent used) and :limit_5h (percent of the 5-hour limit).")

(defvar-local clodhopper--subagents nil
  "This session's subagents: an alist of (ID . plist :type :state :started).")

(defvar-local clodhopper--todos nil
  "This session's task list: a list of plists :subject :status
(pending, in_progress, completed), in order.")

(defvar-local clodhopper--crons nil
  "Prompts this session has scheduled for itself (from its Stop hook).")

(defvar clodhopper-activity nil
  "Recent things Claude Code sessions did, newest first: plists of :time
:session (buffer) :tool :file :command :text :failed.")

(defvar clodhopper-activity-max 200
  "How many activity items to keep.")

(defvar clodhopper-session-change-hook nil
  "Run after a session's state, details or activity change (the Board
redraws itself from this).")

(defun clodhopper--details (details key)
  (cdr (assq key details)))

(defun clodhopper--record-activity (buffer details)
  (let ((tool (clodhopper--details details 'tool)))
    (push (list :time (current-time) :session buffer :tool tool
                :file (clodhopper--details details 'file)
                :command (clodhopper--details details 'command)
                :text (clodhopper--details details 'description)
                :failed (clodhopper--details details 'failed))
          clodhopper-activity)
    (when (> (length clodhopper-activity) clodhopper-activity-max)
      (setcdr (nthcdr (1- clodhopper-activity-max) clodhopper-activity) nil))))

(defun clodhopper--record-task (details event)
  "Keep the task list up to date from a TaskCreated or TaskCompleted hook."
  (let* ((id (clodhopper--details details 'task_id))
         (subject (clodhopper--details details 'subject))
         (item (seq-find (lambda (todo) (equal (plist-get todo :id) id)) clodhopper--todos)))
    (if item
        (when (equal event "TaskCompleted") (plist-put item :status "completed"))
      (setq clodhopper--todos
            (append clodhopper--todos
                    (list (list :id id :subject subject
                                :status (if (equal event "TaskCompleted")
                                            "completed" "pending"))))))))

(defun clodhopper--agent-type (details)
  "The subagent's type in hook DETAILS, or \"agent\" if it has none."
  (let ((type (clodhopper--details details 'agent_type)))
    (if (and (stringp type) (not (string-empty-p type))) type "agent")))

(defun clodhopper-session-event (id event &optional claude-id mode details)
  "Claude Code in the terminal with id ID reached EVENT, the name of a
hook (SessionStart, UserPromptSubmit, Notification, Stop, PostToolUse,
SubagentStart...) or StatusLine.  CLAUDE-ID is its session id, MODE its
permission mode, DETAILS an alist of what happened (see `clod hook').
Marks or unmarks the tab, keeps the Board's details and remembers the
session."
  (let ((buffer (clodhopper--find-session id))
        (lifecycle (member event '("SessionStart" "UserPromptSubmit" "Notification"
                                   "Stop" "SessionEnd"))))
    (when buffer
      (with-current-buffer buffer
        (unless (equal event "StatusLine")
          (setq clodhopper--last-event (float-time)))
        (when (member mode clodhopper-permission-modes)
          (setq clodhopper--permission-mode mode))
        (when (and claude-id (not (equal claude-id "")))
          (unless (equal claude-id clodhopper--claude-id)
            ;; a new session in this tab (e.g. after /clear): no
            ;; conversation yet
            (setq clodhopper--resumable nil
                  clodhopper--todos nil
                  clodhopper--subagents nil))
          (setq clodhopper--claude-id claude-id))
        (pcase event
          ("SessionStart" (setq clodhopper--typed nil))
          ("UserPromptSubmit" (setq clodhopper--resumable t
                                    clodhopper--typed nil))
          ("StatusLine"
           (setq clodhopper--info
                 (list :model (clodhopper--details details 'model)
                       :cost (clodhopper--details details 'cost)
                       :context (clodhopper--details details 'context)
                       :limit_5h (clodhopper--details details 'limit_5h))))
          ((or "PostToolUse" "PostToolUseFailure")
           (setq clodhopper--state 'working)
           (let ((todos (clodhopper--details details 'todos)))
             (when todos
               (setq clodhopper--todos
                     (mapcar (lambda (todo)
                               (list :subject (cdr (assq 'subject todo))
                                     :status (cdr (assq 'status todo))))
                             todos))))
           ;; task-list updates are bookkeeping, not activity
           (unless (member (clodhopper--details details 'tool)
                           '("TodoWrite" "TaskCreate" "TaskUpdate" "TaskList" "TaskGet"))
             (clodhopper--record-activity buffer details)))
          ;; Claude Code's own helpers (prompt suggestions...) stop as
          ;; subagents, with no type and no start: they're left out
          ("SubagentStart"
           (push (cons (clodhopper--details details 'agent_id)
                       (list :type (clodhopper--agent-type details)
                             :state "running" :started (current-time)))
                 clodhopper--subagents))
          ("SubagentStop"
           (let ((agent (assoc (clodhopper--details details 'agent_id) clodhopper--subagents))
                 (type (clodhopper--details details 'agent_type)))
             (cond (agent (plist-put (cdr agent) :state "done"))
                   ((and (stringp type) (not (string-empty-p type)))
                    (push (cons (clodhopper--details details 'agent_id)
                                (list :type type :state "done" :started (current-time)))
                          clodhopper--subagents)))))
          ((or "TaskCreated" "TaskCompleted") (clodhopper--record-task details event))
          ("Stop" (setq clodhopper--crons (clodhopper--details details 'crons))))
        (when lifecycle
          (setq clodhopper--state (pcase event
                                    ("SessionStart" 'starting)
                                    ("UserPromptSubmit" 'working)
                                    ("Notification" 'waiting)
                                    ("Stop" 'done)
                                    ("SessionEnd" 'ended)))
          (when (member event '("Stop" "Notification"))
            (setq clodhopper--turns (1+ clodhopper--turns)))
          (let ((attention (pcase event
                             ("Notification" 'waiting)
                             ("Stop" 'done)
                             (_ nil))))
            (setq clodhopper--attention
                  (and attention (not (clodhopper--looking-at-p buffer)) attention))
            (when clodhopper--attention
              (message "Claude Code: %s %s" (buffer-name buffer)
                       (if (eq attention 'waiting) "needs you" "has finished"))))))
      (when lifecycle
        (mousemacs-tabs-refresh)
        (clodhopper-save-sessions)
        (clodhopper--sync-name buffer))
      (run-hooks 'clodhopper-session-change-hook)
      buffer)))

;; the marker, before the tab's name
(defun clodhopper--tab-name (name-function buffer &rest args)
  (let ((name (apply name-function buffer args)))
    (if (and (buffer-live-p buffer) (buffer-local-value 'clodhopper--attention buffer))
        (concat (propertize " ●" 'face 'clodhopper-attention
                            'help-echo (if (eq (buffer-local-value 'clodhopper--attention buffer)
                                               'waiting)
                                           "Claude Code needs you"
                                         "Claude Code has finished"))
                name)
      name)))
(advice-add 'mousemacs-tab-name :around #'clodhopper--tab-name)

;; looking at a tab clears its marker
(defun clodhopper--clear-attention ()
  (let ((buffer (window-buffer (selected-window))))
    (when (buffer-local-value 'clodhopper--attention buffer)
      (with-current-buffer buffer (setq clodhopper--attention nil))
      (mousemacs-tabs-refresh))))
(add-hook 'post-command-hook #'clodhopper--clear-attention)

;;; Renaming a tab renames its session

(defvar-local clodhopper--typed nil
  "Non-nil if keys have gone to the session since its prompt was last
empty (it started, or a prompt was sent): there may be a draft there,
which `/rename' mustn't be typed into.")

(defvar clodhopper--typing-ourselves nil
  "Non-nil while Clodhopper types into a session itself.")

(defun clodhopper--note-typing (_term &optional key &rest _)
  "Every key sent to a terminal passes here (`vterm--update')."
  (when (and key (eq clodhopper--kind 'claude) (not clodhopper--typing-ourselves))
    (setq clodhopper--typed t)))
(with-eval-after-load 'vterm
  (advice-add 'vterm--update :before #'clodhopper--note-typing))

(defvar-local clodhopper--rename-timer nil
  "The timer waiting for the session to be ready for `/rename'.")

(defun clodhopper--name-for-claude (name)
  "NAME as a one-line name, for `/rename'."
  (string-trim (replace-regexp-in-string "[[:cntrl:]]+" " " name)))

(defun clodhopper--sync-name (buffer)
  "If BUFFER's tab has been renamed, rename its Claude Code session
too (`/rename'), when that's safe: the session is idle (it has started,
or finished its turn) and nothing has been typed at its prompt since it
was last empty.  Otherwise this is tried again after its next turn."
  (when (and (buffer-live-p buffer)
             (eq (buffer-local-value 'clodhopper--kind buffer) 'claude))
    (with-current-buffer buffer
      (let ((name (clodhopper--name-for-claude (buffer-name))))
        (when (and clodhopper--claude-name
                   (not (string-empty-p name))
                   (not (equal name clodhopper--claude-name))
                   (memq clodhopper--state '(starting done))
                   (not clodhopper--typed)
                   (not (timerp clodhopper--rename-timer))
                   (process-live-p (get-buffer-process buffer)))
          (if (clodhopper--ready-p buffer)
              (let ((clodhopper--typing-ourselves t))
                (vterm-send-string (concat "/rename " name))
                (vterm-send-return)
                (setq clodhopper--claude-name name))
            (setq clodhopper--rename-timer
                  (run-at-time 0.5 nil
                               (lambda ()
                                 (when (buffer-live-p buffer)
                                   (with-current-buffer buffer
                                     (setq clodhopper--rename-timer nil))
                                   (clodhopper--sync-name buffer)))))))))))

(defvar clodhopper--sync-names-timer nil)

(defun clodhopper--sync-names ()
  "Rename the sessions whose tabs have been renamed (see
`clodhopper--sync-name'), soon: tabs are renamed by `rename-buffer',
which runs `buffer-list-update-hook'."
  (unless (timerp clodhopper--sync-names-timer)
    (setq clodhopper--sync-names-timer
          (run-at-time 0 nil (lambda ()
                               (setq clodhopper--sync-names-timer nil)
                               (mapc #'clodhopper--sync-name (clodhopper--buffers 'claude)))))))
(add-hook 'buffer-list-update-hook #'clodhopper--sync-names)

;;; Remembering sessions, to reopen them

(defcustom clodhopper-reopen-sessions t
  "Non-nil to reopen, at start-up, the Claude Code sessions that were
open when Emacs last closed (as dock tabs, with their names)."
  :type 'boolean
  :group 'clodhopper)

(defun clodhopper-toggle-reopen-sessions ()
  "Turn reopening Claude Code sessions at start-up on or off (saved)."
  (interactive)
  (customize-save-variable 'clodhopper-reopen-sessions (not clodhopper-reopen-sessions))
  (message "Claude Code sessions %s reopen at start-up"
           (if clodhopper-reopen-sessions "will" "won't")))

(defvar clodhopper-sessions-file
  (if (fboundp 'no-littering-expand-var-file-name)
      (no-littering-expand-var-file-name "clodhopper-sessions.eld")
    (locate-user-emacs-file "clodhopper-sessions.eld"))
  "Where the open Claude Code sessions are remembered.")

(defvar clodhopper--restoring nil
  "Non-nil while reopening sessions, so they aren't saved half-way.")

(defun clodhopper--open-sessions ()
  "The open sessions that can be resumed (they have a conversation),
oldest tab first."
  (seq-filter (lambda (b) (and (buffer-local-value 'clodhopper--claude-id b)
                               (buffer-local-value 'clodhopper--resumable b)))
              (reverse (clodhopper--buffers 'claude))))

(defun clodhopper-save-sessions ()
  "Remember the open Claude Code sessions, to reopen at start-up."
  (unless clodhopper--restoring
    (let ((sessions (mapcar (lambda (b)
                              (with-current-buffer b
                                (list :name (buffer-name)
                                      :id clodhopper--claude-id
                                      :mode clodhopper--permission-mode
                                      :dir default-directory)))
                            (clodhopper--open-sessions))))
      (make-directory (file-name-directory clodhopper-sessions-file) t)
      (with-temp-file clodhopper-sessions-file
        (let ((print-length nil) (print-level nil))
          (prin1 sessions (current-buffer)))))))

(defun clodhopper--session-closed ()
  (when (eq clodhopper--kind 'claude)
    ;; after the buffer has gone
    (run-at-time 0 nil #'clodhopper-save-sessions)))
(add-hook 'kill-buffer-hook #'clodhopper--session-closed)

(defun clodhopper--saved-sessions ()
  (when (file-readable-p clodhopper-sessions-file)
    (ignore-errors
      (with-temp-buffer
        (insert-file-contents clodhopper-sessions-file)
        (read (current-buffer))))))

(defun clodhopper--running-claude-ids ()
  "The session ids of the Claude Code sessions running now, anywhere on
this machine, from `claude agents --json'; `unknown' if it can't be read."
  (condition-case nil
      (with-temp-buffer
        (let* ((output (current-buffer))
               (process (make-process
                         :name "claude-agents" :buffer output :noquery t
                         :connection-type 'pipe :sentinel #'ignore
                         :command (list clodhopper-claude-program "agents" "--json")
                         :stderr (get-buffer-create " *claude agents errors*"))))
          (if (not (with-timeout (5 (delete-process process) nil)
                     (while (process-live-p process)
                       (accept-process-output process 0.1))
                     t))
              'unknown
            (if (and (eq (process-status process) 'exit)
                     (zerop (process-exit-status process)))
                (let ((entries (let ((json-object-type 'alist) (json-array-type 'list)
                                     (json-key-type 'symbol))
                                 (json-read-from-string (buffer-string)))))
                  (delq nil (mapcar (lambda (entry)
                                      (and (consp entry) (cdr (assq 'sessionId entry))))
                                    (and (listp entries) entries))))
              'unknown))))
    (error 'unknown)))

(defun clodhopper-reopen-sessions ()
  "Reopen the Claude Code sessions that were open when Emacs last
closed, as dock tabs with their names, without opening the dock.
Sessions already open, here or elsewhere (agent view lists them), are
left alone: two Claude Codes in one session would both write to it."
  (interactive)
  (when (executable-find clodhopper-claude-program)
    (let* ((clodhopper--restoring t)
           (saved (clodhopper--saved-sessions))
           (running (and saved (clodhopper--running-claude-ids)))
           (elsewhere nil))
      (dolist (session saved)
        (let ((id (plist-get session :id))
              (dir (plist-get session :dir)))
          (when (and (stringp id) (string-match-p "\\`[[:alnum:]-]+\\'" id)
                     (not (seq-find (lambda (b) (equal (buffer-local-value 'clodhopper--claude-id b) id))
                                    (buffer-list)))
                     (or (not (member id (and (listp running) running)))
                         (progn (push (plist-get session :name) elsewhere) nil)))
            (let ((buffer (clodhopper--terminal
                           'claude (plist-get session :name)
                           (clodhopper--claude-command (plist-get session :name)
                                                       (plist-get session :mode) id)
                           (if (and dir (file-directory-p dir)) dir (clodhopper--claude-dir)))))
              (with-current-buffer buffer
                (setq clodhopper--claude-id id
                      clodhopper--claude-name (plist-get session :name)
                      clodhopper--resumable t
                      mousemacs--docked t))))))
      (when elsewhere
        (message "Not reopened, already running elsewhere: %s"
                 (string-join (nreverse elsewhere) ", "))))
    (mousemacs-tabs-refresh)))

(defun clodhopper--reopen-at-startup ()
  (when clodhopper-reopen-sessions
    (clodhopper-reopen-sessions)))
(add-hook 'emacs-startup-hook #'clodhopper--reopen-at-startup)

;;; Paste Image to Claude

(defun clodhopper--save-clipboard-image (file)
  "Save the image on the clipboard to FILE (PNG).  Non-nil if there was one."
  (ignore-errors (delete-file file))
  (cond
   ((eq system-type 'darwin)
    (call-process "osascript" nil nil nil
                  "-e" (format "set f to open for access POSIX file %S with write permission" file)
                  "-e" "try"
                  "-e" "write (the clipboard as «class PNGf») to f"
                  "-e" "end try"
                  "-e" "close access f"))
   ((executable-find "wl-paste")
    (with-temp-file file
      (set-buffer-multibyte nil)
      (call-process "wl-paste" nil t nil "--type" "image/png")))
   ((executable-find "xclip")
    (with-temp-file file
      (set-buffer-multibyte nil)
      (call-process "xclip" nil t nil "-selection" "clipboard" "-t" "image/png" "-o"))))
  (and (file-exists-p file)
       (> (file-attribute-size (file-attributes file)) 0)))

(defun clodhopper-paste-image ()
  "Paste the image on the clipboard into Claude Code (the session on
screen, or the last one used): it is saved as a PNG on the bench, and
its path pasted in, which Claude Code reads as an image."
  (interactive)
  (clodhopper--check-claude)
  (let* ((dir (if (file-directory-p (clodhopper-bench-dir))
                  (expand-file-name "images" (clodhopper-bench-dir))
                temporary-file-directory))
         (file (expand-file-name (format-time-string "clipboard-%Y%m%d-%H%M%S.png") dir)))
    (make-directory dir t)
    (unless (clodhopper--save-clipboard-image file)
      (ignore-errors (delete-file file))
      (user-error "There's no image on the clipboard"))
    (let* ((existing (clodhopper--current-session))
           (buffer (or existing (clodhopper--make-claude))))
      (pop-to-buffer buffer)
      (unless (clodhopper--ready-p buffer)
        (message "Waiting for Claude Code to be ready..."))
      (clodhopper--paste buffer (concat file " ") clodhopper--claude-start-checks))))

(provide 'clodhopper-sessions)

;;; clodhopper-sessions.el ends here
