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
;; - Agent View: `claude agents' itself, in a dock tab.
;;
;; The list is fetched asynchronously, at most every
;; `clodhopper-background-interval' seconds, when the Board redraws;
;; the Board redraws again only if the list has changed.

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

(defvar-local clodhopper--background-id nil
  "In a tab attached to a background session: its id.")
(put 'clodhopper--background-id 'permanent-local t)

(defvar-local clodhopper--agent-view nil
  "Non-nil in the tab running `claude agents'.")
(put 'clodhopper--agent-view 'permanent-local t)

;;; Reading the list

(defun clodhopper-background--parse (text)
  "The background sessions in TEXT, the output of `claude agents --json'.
Interactive sessions (in a terminal, like Clodhopper's tabs) are left
out; so are sessions already attached in a tab."
  (let* ((entries (condition-case nil
                      (let ((json-object-type 'alist) (json-array-type 'list)
                            (json-key-type 'symbol) (json-false nil))
                        (json-read-from-string text))
                    (error nil)))
         (attached (delq nil (mapcar (lambda (b) (buffer-local-value 'clodhopper--background-id b))
                                     (buffer-list)))))
    (seq-filter (lambda (entry)
                  (and (consp entry)
                       (not (equal (cdr (assq 'kind entry)) "interactive"))
                       (not (member (clodhopper-background-id entry) attached))))
                (and (listp entries) entries))))

(defun clodhopper-background-id (entry)
  "The id `claude attach', `logs' and `stop' take for ENTRY: its short
id, else its session id, else its name."
  (seq-find (lambda (v) (and (stringp v) (not (string-empty-p v))))
            (mapcar (lambda (key) (cdr (assq key entry)))
                    '(id shortId short_id sessionId name))))

(defun clodhopper-background-name (entry)
  (or (cdr (assq 'name entry)) (clodhopper-background-id entry) "background"))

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
    (let ((output (generate-new-buffer " *claude agents*")))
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
                   (let ((sessions (clodhopper-background--parse
                                    (with-current-buffer output (buffer-string)))))
                     (unless (equal sessions clodhopper-background-sessions)
                       (setq clodhopper-background-sessions sessions)
                       (run-hooks 'clodhopper-background-change-hook))))
                 (kill-buffer output))))))))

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
  (clodhopper-background--run (list "stop" (clodhopper-background-id entry)))
  (message "Stopped %s" (clodhopper-background-name entry))
  (clodhopper-background-fetch t))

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
