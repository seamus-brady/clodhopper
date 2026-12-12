;;; clodhopper-ide.el --- Claude Code's editor connection, in Emacs  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Claude Code can connect to an editor (as it does to VS Code), which
;; gives it:
;;
;; - what Seamus has selected, or where his cursor is, as he moves
;;   around (no need to send it);
;; - its proposed edits as diffs in the editor, with Accept and Reject
;;   buttons, when it asks permission to edit;
;; - the open files and their problems (Flycheck).
;;
;; Emacs runs one local WebSocket server (127.0.0.1, a random port)
;; that every Clodhopper session connects to.  Claude Code finds it
;; through a lock file (~/.claude/ide/PORT.lock, with a secret token)
;; and the CLAUDE_CODE_SSE_PORT environment variable Clodhopper gives
;; its terminals.  Connections without the token, or from a web page
;; (with an Origin header), are refused.  The messages are MCP
;; (JSON-RPC 2.0).
;;
;; The protocol isn't documented by Anthropic; this follows
;; claudecode.nvim's PROTOCOL.md (reverse-engineered from the VS Code
;; extension).  There is no executeCode tool, and Claude can't save
;; Seamus's files through it.

;;; Code:

(require 'json)
(require 'cl-lib)
(require 'clodhopper-terminal)

(use-package websocket :ensure t)
(require 'websocket)

(defcustom clodhopper-ide t
  "Non-nil to connect Claude Code sessions to Emacs (selection, diffs)."
  :type 'boolean
  :group 'clodhopper)

(defvar clodhopper-ide-lock-dir "~/.claude/ide/"
  "Where Claude Code looks for editors' lock files.")

(defvar clodhopper-ide--server nil "The WebSocket server process.")
(defvar clodhopper-ide--port nil "Its port.")
(defvar clodhopper-ide--token nil "The secret Claude Code must send.")
(defvar clodhopper-ide--clients nil "Connected Claude Code sessions (websockets).")
(defvar clodhopper-ide--pending nil
  "Diffs waiting for Seamus: an alist of (BUFFER . (WS ID TAB-NAME)).")

;;; The lock file Claude Code looks for

(defun clodhopper-ide--lock-file ()
  (expand-file-name (format "%d.lock" clodhopper-ide--port) clodhopper-ide-lock-dir))

(defun clodhopper-ide--write-lock ()
  (let ((dir (expand-file-name clodhopper-ide-lock-dir)))
    (make-directory dir t)
    (set-file-modes dir #o700)
    (let ((file (clodhopper-ide--lock-file)))
      (ignore-errors (delete-file file))
      (with-temp-file file
        (insert (json-encode
                 `((pid . ,(emacs-pid))
                   (workspaceFolders . ,(vector (directory-file-name (clodhopper-workspace-dir))
                                                (directory-file-name (clodhopper-bench-dir))))
                   (ideName . "Clodhopper (Emacs)")
                   (transport . "ws")
                   (authToken . ,clodhopper-ide--token)))))
      (set-file-modes file #o600))))

;;; Who may connect

(defun clodhopper-ide--header (headers name)
  (when (string-match (format "^%s:[ \t]*\\(.*?\\)\r?$" (regexp-quote name)) headers)
    (match-string 1 headers)))

(defun clodhopper-ide--check-handshake (filter process output)
  "Refuse connections to the Clodhopper server without the token, or
from a web page; let the rest through to websocket.el."
  (let* ((ws (process-get process :websocket))
         (server (and ws (websocket-server-conn ws))))
    (if (not (and server (process-get server :clodhopper)
                  (eq (websocket-ready-state ws) 'connecting)))
        (funcall filter process output)
      (let* ((text (concat (or (websocket-inflight-input ws) "") output))
             (case-fold-search t))
        (cond
         ((> (length text) 16384)
          (process-send-string process "HTTP/1.1 431 Request Header Fields Too Large\r\n\r\n")
          (delete-process process))
         ((not (string-match-p "\r\n\r\n" text))
          (setf (websocket-inflight-input ws) text))
         ((clodhopper-ide--header text "Origin")
          (process-send-string process "HTTP/1.1 403 Forbidden\r\n\r\n")
          (delete-process process))
         ((not (equal (clodhopper-ide--header text "x-claude-code-ide-authorization")
                      clodhopper-ide--token))
          (process-send-string process "HTTP/1.1 401 Unauthorized\r\n\r\n")
          (delete-process process))
         (t (setf (websocket-inflight-input ws) nil)
            (funcall filter process text)))))))
(advice-add 'websocket-server-filter :around #'clodhopper-ide--check-handshake)

;;; Starting and stopping

(defun clodhopper-ide-start ()
  "Start the server Claude Code sessions connect to (once)."
  (when (and clodhopper-ide (not (process-live-p clodhopper-ide--server)))
    (setq clodhopper-ide--token (substring (secure-hash 'sha256 (format "%s%s%s" (random t) (emacs-pid) (float-time))) 0 32))
    (let ((tries 0))
      (while (and (not clodhopper-ide--server) (< tries 50))
        (cl-incf tries)
        (let ((port (+ 10000 (random 55535))))
          (condition-case nil
              (setq clodhopper-ide--server
                    (websocket-server port :host 'local :protocol '("mcp")
                                      :on-message #'clodhopper-ide--on-message
                                      :on-open (lambda (ws) (push ws clodhopper-ide--clients))
                                      :on-close (lambda (ws)
                                                  (setq clodhopper-ide--clients
                                                        (delq ws clodhopper-ide--clients))))
                    clodhopper-ide--port port)
            (error nil)))))
    (when clodhopper-ide--server
      (process-put clodhopper-ide--server :clodhopper t)
      (clodhopper-ide--write-lock)
      (add-hook 'kill-emacs-hook #'clodhopper-ide-stop)
      (add-hook 'post-command-hook #'clodhopper-ide--selection-soon))))

(defun clodhopper-ide-stop ()
  "Stop the server and remove its lock file."
  (when clodhopper-ide--port
    (ignore-errors (delete-file (clodhopper-ide--lock-file))))
  (when (process-live-p clodhopper-ide--server)
    (websocket-server-close clodhopper-ide--server))
  (setq clodhopper-ide--server nil clodhopper-ide--port nil clodhopper-ide--clients nil)
  (remove-hook 'post-command-hook #'clodhopper-ide--selection-soon))

(defun clodhopper-ide-environment ()
  "Environment telling Claude Code where Emacs's server is."
  (when (process-live-p clodhopper-ide--server)
    (list (format "CLAUDE_CODE_SSE_PORT=%d" clodhopper-ide--port)
          "ENABLE_IDE_INTEGRATION=true")))

;;; Messages

(defun clodhopper-ide--send (ws message)
  (when (websocket-openp ws)
    (websocket-send-text ws (json-encode (cons '(jsonrpc . "2.0") message)))))

(defun clodhopper-ide--reply (ws id result)
  (clodhopper-ide--send ws `((id . ,id) (result . ,result))))

(defun clodhopper-ide--text (&rest texts)
  "A tool result made of TEXTS."
  `((content . ,(vconcat (mapcar (lambda (text) `((type . "text") (text . ,text))) texts)))))

(defun clodhopper-ide--on-message (ws frame)
  (let* ((msg (ignore-errors
                ;; these settings only for reading: with them on, json-encode
                ;; would write :json-false as the string "json-false"
                (let ((json-object-type 'alist) (json-array-type 'list) (json-false nil))
                  (json-read-from-string (websocket-frame-text frame)))))
         (id (cdr (assq 'id msg)))
         (method (cdr (assq 'method msg)))
         (params (cdr (assq 'params msg))))
    (when (and msg method id)
      (condition-case err
          (pcase method
            ("initialize"
             (clodhopper-ide--reply
              ws id `((protocolVersion . ,(or (cdr (assq 'protocolVersion params)) "2025-03-26"))
                      (capabilities (tools (listChanged . :json-false)))
                      (serverInfo (name . "clodhopper") (version . "1")))))
            ("tools/list" (clodhopper-ide--reply ws id `((tools . ,(clodhopper-ide--tools)))))
            ("prompts/list" (clodhopper-ide--reply ws id '((prompts . []))))
            ("resources/list" (clodhopper-ide--reply ws id '((resources . []))))
            ("ping" (clodhopper-ide--reply ws id (make-hash-table)))
            ("tools/call"
             (let ((result (clodhopper-ide--call ws id (cdr (assq 'name params))
                                                 (cdr (assq 'arguments params)))))
               ;; openDiff answers later, when Seamus decides
               (unless (eq result 'deferred)
                 (clodhopper-ide--reply ws id result))))
            (_ (clodhopper-ide--send ws `((id . ,id) (error (code . -32601)
                                                            (message . ,(format "Method not found: %s" method)))))))
        (error
         (clodhopper-ide--send ws `((id . ,id) (error (code . -32603)
                                                      (message . ,(error-message-string err))))))))))

;;; Tools

(defun clodhopper-ide--schema (props &optional required)
  `((type . "object") (properties . ,(or props (make-hash-table)))
    (required . ,(vconcat required))))

(defun clodhopper-ide--tools ()
  (let ((s '((type . "string"))) (b '((type . "boolean"))))
    (vector
     `((name . "openFile") (description . "Open a file in the editor, optionally selecting a range of text")
       (inputSchema . ,(clodhopper-ide--schema `((filePath . ,s) (preview . ,b) (startText . ,s)
                                                 (endText . ,s) (selectToEndOfLine . ,b)
                                                 (makeFrontmost . ,b))
                                               '("filePath"))))
     `((name . "openDiff") (description . "Show proposed changes to a file for Seamus to accept or reject")
       (inputSchema . ,(clodhopper-ide--schema `((old_file_path . ,s) (new_file_path . ,s)
                                                 (new_file_contents . ,s) (tab_name . ,s))
                                               '("old_file_path" "new_file_path" "new_file_contents" "tab_name"))))
     `((name . "getCurrentSelection") (description . "The selection in the active editor")
       (inputSchema . ,(clodhopper-ide--schema nil)))
     `((name . "getLatestSelection") (description . "The most recent selection in any file")
       (inputSchema . ,(clodhopper-ide--schema nil)))
     `((name . "getOpenEditors") (description . "The files open in the editor")
       (inputSchema . ,(clodhopper-ide--schema nil)))
     `((name . "getWorkspaceFolders") (description . "The workspace folders")
       (inputSchema . ,(clodhopper-ide--schema nil)))
     `((name . "getDiagnostics") (description . "Problems (errors, warnings) in open files")
       (inputSchema . ,(clodhopper-ide--schema `((uri . ,s)))))
     `((name . "checkDocumentDirty") (description . "Whether a file has unsaved changes")
       (inputSchema . ,(clodhopper-ide--schema `((filePath . ,s)) '("filePath"))))
     `((name . "saveDocument") (description . "Save a file (Clodhopper leaves saving to Seamus)")
       (inputSchema . ,(clodhopper-ide--schema `((filePath . ,s)) '("filePath"))))
     `((name . "close_tab") (description . "Close a diff tab")
       (inputSchema . ,(clodhopper-ide--schema `((tab_name . ,s)) '("tab_name"))))
     `((name . "closeAllDiffTabs") (description . "Close all diff tabs")
       (inputSchema . ,(clodhopper-ide--schema nil))))))

(defun clodhopper-ide--json-text (data)
  (clodhopper-ide--text (json-encode data)))

(defun clodhopper-ide--call (ws id name args)
  (let ((arg (lambda (key) (cdr (assq key args)))))
    (pcase name
      ("openFile" (clodhopper-ide--open-file (funcall arg 'filePath) (funcall arg 'startText)
                                             (funcall arg 'endText)))
      ("openDiff" (clodhopper-ide--open-diff ws id (funcall arg 'old_file_path)
                                             (funcall arg 'new_file_path)
                                             (funcall arg 'new_file_contents)
                                             (funcall arg 'tab_name)))
      ((or "getCurrentSelection" "getLatestSelection")
       (let ((sel (clodhopper-ide--selection)))
         (clodhopper-ide--json-text
          (if sel (cons '(success . t) sel)
            '((success . :json-false) (message . "No active editor found"))))))
      ("getOpenEditors"
       (let ((current (window-buffer (or (mousemacs-editor-window) (selected-window)))))
         (clodhopper-ide--json-text
          `((tabs . ,(vconcat
                      (mapcar (lambda (b)
                                `((uri . ,(concat "file://" (buffer-file-name b)))
                                  (isActive . ,(if (eq b current) t :json-false))
                                  (label . ,(buffer-name b))
                                  (languageId . ,(string-remove-suffix "-mode" (symbol-name (buffer-local-value 'major-mode b))))
                                  (isDirty . ,(if (buffer-modified-p b) t :json-false))))
                              (seq-filter #'buffer-file-name (buffer-list)))))))))
      ("getWorkspaceFolders"
       (clodhopper-ide--json-text
        `((success . t)
          (folders . ,(vconcat (mapcar (lambda (dir)
                                         (let ((d (directory-file-name dir)))
                                           `((name . ,(file-name-nondirectory d))
                                             (uri . ,(concat "file://" d)) (path . ,d))))
                                       (list (clodhopper-workspace-dir) (clodhopper-bench-dir)))))
          (rootPath . ,(directory-file-name (clodhopper-workspace-dir))))))
      ("getDiagnostics" (clodhopper-ide--json-text (clodhopper-ide--diagnostics (funcall arg 'uri))))
      ("checkDocumentDirty"
       (let ((b (get-file-buffer (funcall arg 'filePath))))
         (clodhopper-ide--json-text
          (if b `((success . t) (filePath . ,(funcall arg 'filePath))
                  (isDirty . ,(if (buffer-modified-p b) t :json-false)) (isUntitled . :json-false))
            `((success . :json-false) (message . ,(format "Document not open: %s" (funcall arg 'filePath))))))))
      ("saveDocument"
       (clodhopper-ide--json-text
        `((success . :json-false)
          (message . "Clodhopper leaves saving to Seamus: ask him to save the file"))))
      ("close_tab" (clodhopper-ide--close-diff (funcall arg 'tab_name)) (clodhopper-ide--text "TAB_CLOSED"))
      ("closeAllDiffTabs"
       (let ((n 0))
         (dolist (entry clodhopper-ide--pending)
           (when (buffer-live-p (car entry)) (kill-buffer (car entry)) (cl-incf n)))
         (setq clodhopper-ide--pending nil)
         (clodhopper-ide--text (format "CLOSED_%d_DIFF_TABS" n))))
      (_ (error "Unknown tool: %s" name)))))

(defun clodhopper-ide--open-file (file start-text end-text)
  (let* ((buffer (find-file-noselect file t))
         (window (display-buffer buffer)))
    (with-current-buffer buffer
      (when start-text
        (goto-char (point-min))
        (when (search-forward start-text nil t)
          (let ((start (match-beginning 0)))
            (when (and end-text (search-forward end-text nil t))
              (push-mark start t t))
            (goto-char (if end-text (point) start))))
        (when (window-live-p window) (set-window-point window (point)))))
    (clodhopper-ide--text (format "Opened file: %s" file))))

;;; Diffs to accept or reject

(defvar-local clodhopper-ide--diff nil
  "In a proposed-changes tab: (WS ID TAB-NAME NEW-CONTENTS FILE).")

(defun clodhopper-ide--diff-text (old-file new-contents)
  (let ((new (make-temp-file "clod-new")))
    (unwind-protect
        (progn
          (with-temp-file new (insert new-contents))
          (with-temp-buffer
            (call-process "diff" nil t nil "-u"
                          "--label" (concat "a/" (file-name-nondirectory old-file))
                          "--label" (concat "b/" (file-name-nondirectory old-file))
                          (if (file-exists-p old-file) old-file null-device) new)
            (buffer-string)))
      (delete-file new))))

(defun clodhopper-ide--open-diff (ws id old-file new-file contents tab-name)
  "Show Claude's proposed CONTENTS for NEW-FILE as a diff with Accept and
Reject buttons; answer request ID on WS when Seamus decides."
  (clodhopper-ide--close-diff tab-name)
  (let ((buffer (generate-new-buffer (format "Proposed: %s" (file-name-nondirectory new-file)))))
    (with-current-buffer buffer
      (insert (clodhopper-ide--diff-text old-file contents))
      (diff-mode)
      (setq buffer-read-only t
            mousemacs-buffer-area 'editor
            clodhopper-ide--diff (list ws id tab-name contents new-file))
      (setq header-line-format
            (list " Claude proposes changes to " (file-name-nondirectory new-file) "   "
                  (clodhopper-ide--header-button " Accept " #'clodhopper-ide-accept)
                  "  "
                  (clodhopper-ide--header-button " Reject " #'clodhopper-ide-reject)))
      (goto-char (point-min)))
    (push (cons buffer (list ws id tab-name)) clodhopper-ide--pending)
    (display-buffer buffer)
    (message "Claude proposes changes to %s: Accept or Reject at the top of its tab"
             (file-name-nondirectory new-file))
    'deferred))

(defun clodhopper-ide--header-button (label command)
  (propertize label 'face '(:inherit button :box (:line-width 1)) 'mouse-face 'highlight
              'help-echo (format "%s the proposed changes" (string-trim label))
              'local-map (let ((map (make-sparse-keymap)))
                           (define-key map [header-line mouse-1] command)
                           map)))

(defun clodhopper-ide--decide (buffer accept)
  (with-current-buffer buffer
    (pcase-let ((`(,ws ,id ,tab-name ,contents ,_file) clodhopper-ide--diff))
      (when ws
        (clodhopper-ide--reply ws id (if accept
                                         (clodhopper-ide--text "FILE_SAVED" contents)
                                       (clodhopper-ide--text "DIFF_REJECTED" tab-name))))
      (setq clodhopper-ide--diff nil)))
  (setq clodhopper-ide--pending (assq-delete-all buffer clodhopper-ide--pending))
  (kill-buffer buffer))

(defun clodhopper-ide-accept (&optional _event)
  "Accept Claude's proposed changes (Claude Code then writes the file)."
  (interactive)
  (let ((buffer (seq-find (lambda (b) (buffer-local-value 'clodhopper-ide--diff b))
                          (cons (current-buffer) (mapcar #'car clodhopper-ide--pending)))))
    (when buffer (clodhopper-ide--decide buffer t))))

(defun clodhopper-ide-reject (&optional _event)
  "Reject Claude's proposed changes."
  (interactive)
  (let ((buffer (seq-find (lambda (b) (buffer-local-value 'clodhopper-ide--diff b))
                          (cons (current-buffer) (mapcar #'car clodhopper-ide--pending)))))
    (when buffer (clodhopper-ide--decide buffer nil))))

(defun clodhopper-ide--close-diff (tab-name)
  "Close the diff tab TAB-NAME, if any (without answering it)."
  (dolist (entry clodhopper-ide--pending)
    (when (equal (nth 3 entry) tab-name)
      (when (buffer-live-p (car entry))
        (with-current-buffer (car entry) (setq clodhopper-ide--diff nil))
        (kill-buffer (car entry)))
      (setq clodhopper-ide--pending (delq entry clodhopper-ide--pending)))))

;; closing a proposed-changes tab by hand rejects it
(defun clodhopper-ide--diff-killed ()
  (when clodhopper-ide--diff
    (pcase-let ((`(,ws ,id ,tab-name . ,_) clodhopper-ide--diff))
      (setq clodhopper-ide--diff nil)
      (clodhopper-ide--reply ws id (clodhopper-ide--text "DIFF_REJECTED" tab-name)))))
(add-hook 'kill-buffer-hook #'clodhopper-ide--diff-killed)

;;; Diagnostics, from Flycheck

(defun clodhopper-ide--diagnostics (uri)
  (let ((file (and uri (string-remove-prefix "file://" uri))))
    (vconcat
     (delq nil
           (mapcar
            (lambda (b)
              (when (and (buffer-file-name b) (or (not file) (equal (buffer-file-name b) file))
                         (buffer-local-value 'flycheck-mode b))
                (with-current-buffer b
                  `((uri . ,(concat "file://" (buffer-file-name b)))
                    (diagnostics
                     . ,(vconcat
                         (mapcar (lambda (e)
                                   (let ((line (max 0 (1- (or (flycheck-error-line e) 1))))
                                         (col (max 0 (1- (or (flycheck-error-column e) 1)))))
                                     `((message . ,(flycheck-error-message e))
                                       (severity . ,(pcase (flycheck-error-level e)
                                                      ('error "Error") ('warning "Warning") (_ "Information")))
                                       (range (start (line . ,line) (character . ,col))
                                              (end (line . ,line) (character . ,col)))
                                       (source . ,(format "%s" (flycheck-error-checker e))))))
                                 (bound-and-true-p flycheck-current-errors))))))))
            (buffer-list))))))

;;; The selection, as Seamus moves around

(defvar clodhopper-ide--last-selection nil)
(defvar clodhopper-ide--selection-timer nil)

(defun clodhopper-ide--selection ()
  "The selection (or cursor) in the editor's file window: an alist with
0-based lines and characters, the end exclusive; nil if no file."
  (let* ((window (mousemacs-editor-window))
         (buffer (and window (window-buffer window)))
         (file (and buffer (buffer-file-name buffer))))
    (when file
      (with-current-buffer buffer
        (let* ((point (window-point window))
               (active (and mark-active (mark t) (/= (mark t) point)))
               (start (if active (min (mark t) point) point))
               (end (if active (max (mark t) point) point))
               (pos (lambda (p)
                      (save-excursion
                        (goto-char p)
                        `((line . ,(1- (line-number-at-pos p)))
                          (character . ,(- p (line-beginning-position))))))))
          `((text . ,(if active (buffer-substring-no-properties start end) ""))
            (filePath . ,file)
            (fileUrl . ,(concat "file://" file))
            (selection (start . ,(funcall pos start)) (end . ,(funcall pos end))
                       (isEmpty . ,(if active :json-false t)))))))))

(defun clodhopper-ide--send-selection ()
  (setq clodhopper-ide--selection-timer nil)
  (when clodhopper-ide--clients
    (let ((sel (clodhopper-ide--selection)))
      (when (and sel (not (equal sel clodhopper-ide--last-selection)))
        (setq clodhopper-ide--last-selection sel)
        (dolist (ws clodhopper-ide--clients)
          (clodhopper-ide--send ws `((method . "selection_changed") (params . ,sel))))))))

(defun clodhopper-ide--selection-soon ()
  "After a command, tell the sessions about the selection (debounced)."
  (when (and clodhopper-ide--clients (not (timerp clodhopper-ide--selection-timer)))
    (setq clodhopper-ide--selection-timer
          (run-with-idle-timer 0.2 nil #'clodhopper-ide--send-selection))))

(provide 'clodhopper-ide)

;;; clodhopper-ide.el ends here
