;;; clodhopper-background.el --- Claude Code's background sessions  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Claude Code can run sessions in the background (`claude --bg', or
;; dispatched from agent view, `claude agents').  They have no tab, so
;; Clodhopper's hooks never see them.  This reads them from
;; `claude agents --json' for the Board's Background section, and does
;; what the Board's buttons ask:
;;
;; - Attach: open the session in a dock tab (`claude attach ID');
;; - Logs: show its recent output in a dock terminal tab (`claude logs ID');
;; - Stop: stop it (`claude stop ID'); its conversation is kept;
;; - Agent View: `claude agents' itself, in a dock tab;
;; - New Background: start one (`claude --bg'), from a prompt.
;;
;; The list is fetched asynchronously, at most every
;; `clodhopper-background-interval' seconds: when the Board redraws, and
;; on a timer while there are background sessions to watch.  The Board
;; redraws again only if the list has changed.
;;
;; When a session finishes its turn, or stops to ask, it gets the ●
;; marker: on the Board, or on its tab if it is attached.  Attach, Logs
;; or Stop clears it on the Board; looking at the tab clears it there.
;;
;; The same list also corrects the dock's sessions.  No hook fires when
;; the user refuses a permission (a proposed edit's Reject, or No in
;; the terminal): the turn just stops.  A tab whose hooks last said
;; `working' while Claude Code lists its session as idle is marked as
;; needing the user.

;;; Code:

(require 'json)
(require 'clodhopper-terminal)
(require 'clodhopper-sessions)
(require 'clodhopper-api)

(defcustom clodhopper-background-interval 10
  "The fewest seconds between two readings of `claude agents --json'."
  :type 'integer
  :group 'clodhopper)

(defvar clodhopper-background-sessions nil
  "Claude Code's background sessions, as `claude agents --json' last
listed them: alists, with keys such as id, sessionId, name, status, cwd
and startedAt.")

(defvar clodhopper-background--fetched nil
  "When `claude agents --json' last ran.")

(defvar clodhopper-background--process nil
  "The running `claude agents --json', if any.")

(defvar clodhopper-background-change-hook nil
  "Run when the list of background sessions changes.")

(defvar clodhopper-background--states nil
  "What each background session was last seen doing: an alist of
(ID . STATE), STATE being `working', `waiting' (it needs the user) or
`done'.")

(defvar clodhopper-background--started nil
  "Ids of sessions started from Clodhopper that `claude agents' hasn't
listed yet: they count as working when first seen, so they're marked
even if they finish before then.")

(defvar clodhopper-background-attention nil
  "Background sessions (not attached) wanting the user: an alist of
(ID . `waiting' or `done'), shown as ● on the Board.")

(defvar clodhopper-background--attention-drawn nil
  "The marks as the Board last drew them.")

(defvar-local clodhopper--background-id nil
  "In a tab attached to a background session: its id.")
(put 'clodhopper--background-id 'permanent-local t)

(defvar-local clodhopper--agent-view nil
  "Non-nil in the tab running `claude agents'.")
(put 'clodhopper--agent-view 'permanent-local t)

;;; Reading the list

(defun clodhopper-background--all-entries (text)
  "Every session in TEXT, the output of `claude agents --json'."
  (let ((entries (condition-case nil
                     (let ((json-object-type 'alist) (json-array-type 'list)
                           (json-key-type 'symbol) (json-false nil))
                       (json-read-from-string text))
                   (error nil))))
    (seq-filter #'consp (and (listp entries) entries))))

(defun clodhopper-background--background (entries)
  "The background sessions in ENTRIES.  Interactive sessions (in a
terminal, like Clodhopper's tabs) are left out."
  (seq-remove (lambda (entry) (equal (cdr (assq 'kind entry)) "interactive"))
              entries))

(defun clodhopper-background--entries (text)
  "All the background sessions in TEXT, the output of
`claude agents --json'."
  (clodhopper-background--background (clodhopper-background--all-entries text)))

(defun clodhopper-background--attached (id)
  "The tab attached to background session ID, or nil."
  (seq-find (lambda (b) (equal (buffer-local-value 'clodhopper--background-id b) id))
            (buffer-list)))

(defun clodhopper-background--parse (text)
  "The background sessions in TEXT, the output of `claude agents --json',
for the Board: those not attached in a tab."
  (seq-remove (lambda (entry) (clodhopper-background--attached (clodhopper-background-id entry)))
              (clodhopper-background--entries text)))

(defun clodhopper-background-id (entry)
  "The id `claude attach', `logs' and `stop' take for ENTRY: its short
id, else its session id, else its name."
  (seq-find (lambda (v) (and (stringp v) (not (string-empty-p v))))
            (mapcar (lambda (key) (cdr (assq key entry)))
                    '(id shortId short_id sessionId name))))

(defun clodhopper-background-name (entry)
  (or (cdr (assq 'name entry)) (clodhopper-background-id entry) "background"))

(defun clodhopper-background-state (entry)
  "What ENTRY is doing: `working', `waiting' (it needs the user) or
`done'.  From its state (\"working\", \"done\"...), else its status
(\"busy\", \"idle\")."
  (let ((state (cdr (assq 'state entry)))
        (status (cdr (assq 'status entry))))
    (cond ((member state '("working" "running" "busy")) 'working)
          ((member state '("done" "idle" "finished" "completed")) 'done)
          ((and (stringp state) (not (string-empty-p state))) 'waiting)
          ((equal status "busy") 'working)
          (t 'done))))

(defun clodhopper-background--notice (entry state)
  "ENTRY has stopped working, and is now in STATE (`done' or `waiting'):
mark it, on its tab if it is attached, else on the Board."
  (let* ((id (clodhopper-background-id entry))
         (tab (clodhopper-background--attached id)))
    (if tab
        (unless (clodhopper--looking-at-p tab)
          (with-current-buffer tab (setq clodhopper--attention state))
          (mousemacs-tabs-refresh))
      (setf (alist-get id clodhopper-background-attention nil nil #'equal) state))
    (unless (and tab (clodhopper--looking-at-p tab))
      (message "Background: %s %s" (clodhopper-background-name entry)
               (if (eq state 'waiting) "needs you" "has finished")))))

(defun clodhopper-background--update (entries)
  "Take in ENTRIES, every background session `claude agents' listed:
mark those that have stopped working, and update the Board's list."
  (let ((states nil))
    (dolist (entry entries)
      (let* ((id (clodhopper-background-id entry))
             (state (clodhopper-background-state entry))
             (before (or (alist-get id clodhopper-background--states nil nil #'equal)
                         (and (member id clodhopper-background--started) 'working))))
        (setq clodhopper-background--started (delete id clodhopper-background--started))
        (push (cons id state) states)
        (cond ((eq state 'working)
               (setq clodhopper-background-attention
                     (assoc-delete-all id clodhopper-background-attention)))
              ((and (not (eq state before))
                    ;; seen working before, or asking from the start
                    (or (eq before 'working) (eq state 'waiting)))
               (clodhopper-background--notice entry state)))))
    (setq clodhopper-background--states states)
    ;; forget the marks of sessions that have gone
    (setq clodhopper-background-attention
          (seq-filter (lambda (a) (assoc (car a) states)) clodhopper-background-attention))
    (let ((sessions (seq-remove (lambda (entry)
                                  (clodhopper-background--attached (clodhopper-background-id entry)))
                                entries)))
      (unless (and (equal sessions clodhopper-background-sessions)
                   (equal clodhopper-background-attention clodhopper-background--attention-drawn))
        (setq clodhopper-background-sessions sessions
              clodhopper-background--attention-drawn (copy-tree clodhopper-background-attention))
        (run-hooks 'clodhopper-background-change-hook)))))

(defvar clodhopper-background-settle 5
  "Seconds after a session's last hook event before an idle listing
counts: the list can lag behind the hooks.")

(defun clodhopper-background--correct-tabs (entries read-at)
  "Mark the dock sessions that stopped without saying so: their hooks
last said `working', but ENTRIES (`claude agents --json', read at
READ-AT, a `float-time') list them as idle, with no hook event since
`clodhopper-background-settle' seconds before the reading.  That
happens when the user refuses a permission."
  (let ((changed nil))
    (dolist (buffer (clodhopper--buffers 'claude))
      (with-current-buffer buffer
        (let ((entry (and clodhopper--claude-id
                          (seq-find (lambda (e) (equal (cdr (assq 'sessionId e)) clodhopper--claude-id))
                                    entries))))
          (when (and entry
                     (eq clodhopper--state 'working)
                     (equal (cdr (assq 'status entry)) "idle")
                     clodhopper--last-event
                     (> (- read-at clodhopper--last-event) clodhopper-background-settle))
            (setq clodhopper--state 'waiting
                  clodhopper--turns (1+ clodhopper--turns)
                  changed t)
            (unless (clodhopper--looking-at-p buffer)
              (setq clodhopper--attention 'waiting)
              (message "Claude Code: %s needs you" (buffer-name buffer)))))))
    (when changed
      (mousemacs-tabs-refresh)
      (run-hooks 'clodhopper-session-change-hook))))

(defun clodhopper-background-seen (entry)
  "The user has dealt with ENTRY: take its ● off the Board."
  (setq clodhopper-background-attention
        (assoc-delete-all (clodhopper-background-id entry) clodhopper-background-attention)))

(defun clodhopper-background-fetch (&optional force)
  "Read `claude agents --json' in the background, unless it ran less than
`clodhopper-background-interval' seconds ago (FORCE: read it anyway).
Runs `clodhopper-background-change-hook' if the list has changed."
  (when (and (executable-find clodhopper-claude-program)
             (not (process-live-p clodhopper-background--process))
             (or force (null clodhopper-background--fetched)
                 (> (float-time (time-subtract nil clodhopper-background--fetched))
                    clodhopper-background-interval)))
    (setq clodhopper-background--fetched (current-time))
    (let ((output (generate-new-buffer " *claude agents*"))
          (read-at (float-time)))
      (setq clodhopper-background--process
            (make-process
             :name "claude-agents" :buffer output :noquery t
             :connection-type 'pipe
             :command (list clodhopper-claude-program "agents" "--json")
             :stderr (get-buffer-create " *claude agents errors*")
             :sentinel
             (lambda (process _event)
               (unless (process-live-p process)
                 (when (and (eq (process-status process) 'exit)
                            (zerop (process-exit-status process)))
                   (let ((entries (clodhopper-background--all-entries
                                   (with-current-buffer output (buffer-string)))))
                     (clodhopper-background--correct-tabs entries read-at)
                     (clodhopper-background--update (clodhopper-background--background entries))))
                 (kill-buffer output))))))))

;; While there are background sessions to watch (or a tab attached to
;; one), or a dock session working, read the list on a timer, so
;; markers come on with the Board closed too.
(defun clodhopper-background--tick ()
  (when (or clodhopper-background--states clodhopper-background--started
            (seq-find (lambda (b) (buffer-local-value 'clodhopper--background-id b)) (buffer-list))
            (seq-find (lambda (b) (eq (buffer-local-value 'clodhopper--state b) 'working))
                      (clodhopper--buffers 'claude)))
    (clodhopper-background-fetch)))

(defvar clodhopper-background--timer
  (run-at-time 15 15 #'clodhopper-background--tick))

;;; What the Board's buttons do

(defun clodhopper-background--run (args)
  "Run Claude Code with ARGS; its output, as a string."
  (with-temp-buffer
    (apply #'call-process clodhopper-claude-program nil t nil args)
    (buffer-string)))

(defun clodhopper-background-attach (entry)
  "Open background session ENTRY in a dock tab.  Closing the tab
leaves the session running in the background."
  (clodhopper--check-claude)
  (clodhopper-background-seen entry)
  (let* ((id (clodhopper-background-id entry))
         (dir (cdr (assq 'cwd entry)))
         (buffer (or (seq-find (lambda (b) (equal (buffer-local-value 'clodhopper--background-id b) id))
                               (buffer-list))
                     (clodhopper--terminal
                      'terminal (clodhopper-background-name entry)
                      (concat clodhopper-claude-program " attach " (shell-quote-argument id))
                      (if (and (stringp dir) (file-directory-p dir)) dir (clodhopper--claude-dir))))))
    (with-current-buffer buffer
      (setq clodhopper--background-id id))
    (setq clodhopper-background-sessions (delq entry clodhopper-background-sessions))
    (run-hooks 'clodhopper-background-change-hook)
    (pop-to-buffer buffer)))

(defvar-local clodhopper--background-logs nil
  "In a tab showing a background session's logs: the session's id.")
(put 'clodhopper--background-logs 'permanent-local t)

(defun clodhopper-background-logs (entry)
  "Show background session ENTRY's recent output in a dock tab.
`claude logs' prints the session's screen as a terminal would draw it,
so it runs in a terminal tab, which replaces the last one for ENTRY."
  (clodhopper--check-claude)
  (clodhopper-background-seen entry)
  (run-hooks 'clodhopper-background-change-hook)
  (let* ((id (clodhopper-background-id entry))
         (old (seq-find (lambda (b) (equal (buffer-local-value 'clodhopper--background-logs b) id))
                        (buffer-list))))
    (when old
      (let ((kill-buffer-query-functions nil)) (kill-buffer old)))
    (let ((buffer (get-buffer
                   (cdr (assq 'name (clodhopper-api-terminal
                                     (list :name (format "Logs: %s" (clodhopper-background-name entry))
                                           :dir (clodhopper--claude-dir)
                                           :command (concat clodhopper-claude-program " logs "
                                                            (shell-quote-argument id))
                                           :focus t)))))))
      (with-current-buffer buffer
        (setq clodhopper--background-logs id))
      buffer)))

(defun clodhopper-background-stop (entry)
  "Stop background session ENTRY.  Its conversation is kept."
  (clodhopper--check-claude)
  (clodhopper-background-seen entry)
  (clodhopper-background--run (list "stop" (clodhopper-background-id entry)))
  (message "Stopped %s" (clodhopper-background-name entry))
  (clodhopper-background-fetch t))

(defun clodhopper-background--start-args (prompt name mode)
  "The arguments to `claude' starting PROMPT in the background, called
NAME, in permission MODE."
  (append '("--bg")
          (and name (not (string-empty-p name)) (list "--name" name))
          (and mode (list "--permission-mode" mode))
          (list prompt)))

(defun clodhopper-new-background-session (prompt name dir)
  "Start a Claude Code session in the background (`claude --bg'), working
on PROMPT, called NAME, in folder DIR, in the permission mode of
Clodhopper's sessions (`clodhopper-claude-permission-mode').  It shows
on the Board's Background section, and gets ● when it is done."
  (interactive
   (list (read-string "Prompt for the background session: ")
         (read-string "Name (optional): ")
         (read-directory-name "Folder: " (clodhopper--claude-dir) nil t)))
  (clodhopper--check-claude)
  (when (string-empty-p (string-trim prompt))
    (user-error "The prompt is empty"))
  (let ((output (generate-new-buffer " *claude --bg*"))
        (default-directory (file-name-as-directory (expand-file-name dir))))
    (make-process
     :name "claude-bg" :buffer output :noquery t :connection-type 'pipe
     :command (cons clodhopper-claude-program
                    (clodhopper-background--start-args prompt name clodhopper-claude-permission-mode))
     :sentinel
     (lambda (process _event)
       (unless (process-live-p process)
         (let ((text (string-trim (with-current-buffer output (buffer-string)))))
           (kill-buffer output)
           (if (and (eq (process-status process) 'exit) (zerop (process-exit-status process)))
               ;; "backgrounded · ID · NAME": watch it from the start, so
               ;; it is marked even if it finishes before the next look
               (let ((id (and (string-match "backgrounded · \\([[:alnum:]-]+\\)" text)
                              (match-string 1 text))))
                 (when id (push id clodhopper-background--started))
                 (message "Started in the background: %s"
                          (or (car (split-string text "\n")) "")))
             (message "Couldn't start a background session: %s"
                      (car (last (split-string text "\n" t))))))
         (clodhopper-background-fetch t))))))

(defun clodhopper-agent-view ()
  "Open Claude Code's agent view (`claude agents') in a dock tab: its
background sessions, and new ones to start."
  (interactive)
  (clodhopper--check-claude)
  (pop-to-buffer
   (or (seq-find (lambda (b) (and (buffer-local-value 'clodhopper--agent-view b)
                                  (process-live-p (get-buffer-process b))))
                 (buffer-list))
       (with-current-buffer (clodhopper--terminal 'terminal "Agent View"
                                                  (concat clodhopper-claude-program " agents")
                                                  (clodhopper--claude-dir))
         (setq clodhopper--agent-view t)
         (current-buffer)))))

(provide 'clodhopper-background)

;;; clodhopper-background.el ends here
