;;; clodhopper-schedule.el --- Scheduled prompts, and the user's todo list for Claude  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Scheduled prompts: ~/Clod/workspace/schedule.json, a list of
;;
;;   {"name": "Claude: morning", "at": "09:00", "days": "weekdays",
;;    "prompt": "Triage new issues...", "enabled": true}
;;
;; "days" is "daily", "weekdays", "weekends" or days like "mon,wed,fri".
;; While Emacs is open, at that time the prompt is sent to the session
;; called NAME, starting it if needed.  The user and Claude can both edit
;; the file; the Board shows it, with Run Now and Add buttons.
;;
;; The user's todo list for Claude: ~/Clod/workspace/TODO.md, a Markdown
;; checklist ("- [ ] @web: add rate limiting").  The Board shows it with
;; clickable boxes; Claude reads it and ticks what it has done.

;;; Code:

(require 'json)
(require 'clodhopper-terminal)

;;; Scheduled prompts

(defun clodhopper-schedule-file ()
  (expand-file-name "schedule.json" (clodhopper-workspace-dir)))

(defun clodhopper-schedules ()
  "The scheduled prompts, as a list of alists, or nil."
  (let ((file (clodhopper-schedule-file)))
    (when (file-readable-p file)
      (condition-case nil
          (let ((json-object-type 'alist) (json-array-type 'list) (json-false nil))
            (let ((data (json-read-file file)))
              (and (listp data) (seq-filter #'consp data))))
        (error nil)))))

(defun clodhopper--write-schedules (schedules)
  (with-temp-file (clodhopper-schedule-file)
    (let ((json-encoding-pretty-print t))
      (insert (json-encode (vconcat schedules)) "\n"))))

(defconst clodhopper--weekdays '("sun" "mon" "tue" "wed" "thu" "fri" "sat"))

(defun clodhopper--schedule-day-p (days &optional time)
  "Non-nil if DAYS (\"daily\", \"weekdays\", \"mon,fri\"...) includes TIME's day."
  (let ((dow (string-to-number (format-time-string "%w" time))))
    (pcase (downcase (or days "daily"))
      ("daily" t)
      ("weekdays" (<= 1 dow 5))
      ("weekends" (memq dow '(0 6)))
      (list (member (nth dow clodhopper--weekdays)
                    (mapcar (lambda (d) (substring (downcase (string-trim d)) 0 (min 3 (length (string-trim d)))))
                            (split-string list "," t)))))))

(defun clodhopper-schedule-enabled-p (item)
  "Non-nil unless ITEM says \"enabled\": false."
  (let ((enabled (assq 'enabled item)))
    (or (not enabled) (cdr enabled))))

(defun clodhopper-schedule-describe (item)
  "A short description of schedule ITEM, e.g. \"Weekdays 09:00\"."
  (let ((days (or (cdr (assq 'days item)) "daily")))
    (format "%s %s" (capitalize days) (or (cdr (assq 'at item)) "?"))))

(defvar clodhopper--schedule-ran nil
  "Keys of schedule items already run, (NAME . DATE-TIME), so each
runs once at its time.")

(defun clodhopper-schedule-run (item)
  "Send ITEM's prompt to its session now, starting the session if needed."
  (interactive)
  (let* ((name (or (cdr (assq 'name item)) "Claude: scheduled"))
         (prompt (cdr (assq 'prompt item)))
         (existing (seq-find (lambda (b) (equal (buffer-name b) name))
                             (clodhopper--buffers 'claude))))
    (unless (and prompt (not (string-empty-p prompt)))
      (user-error "Schedule %s has no prompt" name))
    (clodhopper--check-claude)
    (let ((buffer (or existing (clodhopper--make-claude name))))
      (with-current-buffer buffer (setq mousemacs--docked t))
      (clodhopper--when-ready buffer
                              (lambda ()
                                (vterm-send-string prompt t)
                                (vterm-send-return))
                              (if existing 50 clodhopper--claude-start-checks))
      (message "Scheduled prompt sent to %s" name)
      buffer)))

(defun clodhopper--schedule-tick ()
  "Run the schedule items due this minute."
  (let ((now (format-time-string "%H:%M"))
        (today (format-time-string "%F")))
    (dolist (item (clodhopper-schedules))
      (let ((key (cons (cdr (assq 'name item)) (concat today " " now))))
        (when (and (clodhopper-schedule-enabled-p item)
                   (equal (cdr (assq 'at item)) now)
                   (clodhopper--schedule-day-p (cdr (assq 'days item)))
                   (not (member key clodhopper--schedule-ran)))
          (push key clodhopper--schedule-ran)
          (condition-case err
              (clodhopper-schedule-run item)
            (error (message "Scheduled prompt %s failed: %s"
                            (cdr (assq 'name item)) (error-message-string err)))))))))

(defvar clodhopper--schedule-timer nil)

(defun clodhopper-schedule-start ()
  "Check the schedule every minute, on the minute."
  (when (timerp clodhopper--schedule-timer)
    (cancel-timer clodhopper--schedule-timer))
  (setq clodhopper--schedule-timer
        (run-at-time (- 60 (mod (truncate (float-time)) 60)) 60
                     #'clodhopper--schedule-tick)))

(defun clodhopper-schedule-add (name at days prompt)
  "Add a scheduled prompt: send PROMPT to session NAME at AT (HH:MM) on DAYS."
  (interactive
   (list (read-string "Session name: " "Claude: ")
         (let ((at (read-string "Time (HH:MM, 24-hour): " "09:00")))
           (unless (string-match-p "\\`[0-2][0-9]:[0-5][0-9]\\'" at)
             (user-error "Give the time as HH:MM, e.g. 09:00"))
           at)
         (completing-read "Days: " '("daily" "weekdays" "weekends" "mon,wed,fri") nil nil
                          nil nil "weekdays")
         (read-string "Prompt: ")))
  (clodhopper--write-schedules
   (append (clodhopper-schedules)
           (list `((name . ,name) (at . ,at) (days . ,days) (prompt . ,prompt)
                   (enabled . t)))))
  (run-hooks 'clodhopper-session-change-hook)
  (message "Scheduled: %s %s for %s" days at name))

(defun clodhopper-schedule-open ()
  "Open the schedule file, to edit it."
  (interactive)
  (unless (file-exists-p (clodhopper-schedule-file))
    (clodhopper--write-schedules nil))
  (find-file (clodhopper-schedule-file)))

;;; The user's todo list for Claude

(defun clodhopper-todo-file ()
  (expand-file-name "TODO.md" (clodhopper-workspace-dir)))

(defun clodhopper-todos ()
  "The checklist items in TODO.md: plists :line :done :text."
  (let ((file (clodhopper-todo-file))
        items)
    (when (file-readable-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (goto-char (point-min))
        (while (re-search-forward "^[ \t]*[-*] \\[\\([ xX]\\)\\] \\(.*\\)$" nil t)
          (push (list :line (line-number-at-pos (match-beginning 0))
                      :done (not (equal (match-string 1) " "))
                      :text (match-string 2))
                items))))
    (nreverse items)))

(defun clodhopper-todo-toggle (line)
  "Tick or untick the checklist item on LINE of TODO.md, and save it."
  (let ((buffer (find-file-noselect (clodhopper-todo-file))))
    (with-current-buffer buffer
      (when (buffer-modified-p)
        (user-error "TODO.md has unsaved changes: save it first"))
      (save-excursion
        (goto-char (point-min))
        (forward-line (1- line))
        (when (re-search-forward "\\[\\([ xX]\\)\\]" (line-end-position) t)
          (replace-match (if (equal (match-string 1) " ") "x" " ") t t nil 1)
          (save-buffer))))
    (run-hooks 'clodhopper-session-change-hook)))

(defun clodhopper-todo-add (text)
  "Add TEXT to the user's todo list for Claude."
  (interactive (list (read-string "New todo for Claude: ")))
  (let ((buffer (find-file-noselect (clodhopper-todo-file))))
    (with-current-buffer buffer
      (when (buffer-modified-p)
        (user-error "TODO.md has unsaved changes: save it first"))
      (goto-char (point-max))
      (unless (bolp) (insert "\n"))
      (insert "- [ ] " text "\n")
      (save-buffer)))
  (run-hooks 'clodhopper-session-change-hook))

(defun clodhopper-todo-open ()
  "Open TODO.md, the user's todo list for Claude."
  (interactive)
  (find-file (clodhopper-todo-file)))

(provide 'clodhopper-schedule)

;;; clodhopper-schedule.el ends here
