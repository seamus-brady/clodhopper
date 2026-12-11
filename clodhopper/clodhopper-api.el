;;; clodhopper-api.el --- Scripting Clodhopper: tabs, the dock, terminals  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; What a program (usually Claude Code, running in the dock) can do to
;; the editor around it.  Each operation is a Lisp function,
;; `clodhopper-api-OPERATION', taking a plist of arguments, and the
;; `clod' command (bin/clod) calls them from a terminal:
;;
;;   clod tabs                          list the tabs, by area
;;   clod open FILE[:LINE]              open a file in the editor
;;   clod show NAME [--dock] [--diff]   show text (stdin) as a tab
;;   clod terminal NAME [-- COMMAND]    a terminal tab in the dock
;;   clod claude NAME                   a new Claude Code session
;;   clod send NAME [--enter]           type text (stdin) into a terminal
;;   clod focus|close NAME, clod move NAME dock|editor [--focus], clod rename NAME NEW
;;   clod dock show|hide|bottom|right
;;   clod message TEXT
;;   clod eval                          run Lisp (stdin), print the result
;;
;; `clod' passes a request to `clodhopper-api-run' as a JSON file, and
;; reads the reply from another, so nothing needs quoting.
;;
;; Tabs are named by their buffer names, as `clod tabs' lists them.
;; Nothing here asks a question (that would hang the caller), and
;; nothing closes a tab with unsaved changes.

;;; Code:

(require 'json)
(require 'clodhopper-terminal)

(defvar-local clodhopper--view nil
  "Non-nil in tabs made by `clodhopper-api-show'.")
(put 'clodhopper--view 'permanent-local t)

;;; Helpers

(defun clodhopper-api--tab (name)
  "The live buffer called NAME, or an error."
  (or (get-buffer name)
      (error "No tab called %S (see: clod tabs)" name)))

(defun clodhopper-api--kind (buffer)
  (with-current-buffer buffer
    (cond (clodhopper--kind (symbol-name clodhopper--kind))
          (buffer-file-name "file")
          (clodhopper--view "view")
          ((eq (mousemacs-buffer-area buffer) 'dock) "output")
          (t "other"))))

(defun clodhopper-api--keep-focus (buffer fn)
  "Call FN, which shows BUFFER somewhere, without taking focus.
Afterwards the selected window is selected again.  If it is the dock,
it also shows what it showed before, unless that was BUFFER itself:
the caller is usually a session in the dock with Seamus typing to it,
and a tab shown in its window would get his typing.  BUFFER still
gets its tab in its area."
  (let* ((window (selected-window))
         (shown (window-buffer window))
         (dock (eq window (mousemacs-dock-window))))
    (prog1 (funcall fn)
      (when (window-live-p window)
        (when (and dock
                   (buffer-live-p shown)
                   (not (eq shown buffer))
                   (not (eq (window-buffer window) shown)))
          (set-window-buffer window shown))
        (select-window window)
        (mousemacs-tabs-refresh)))))

(defun clodhopper-api--show (buffer focus)
  "Show BUFFER in its area; select it if FOCUS.  Return its window,
or nil if it is a tab there but not shown (see
`clodhopper-api--keep-focus')."
  (let ((window (if focus (progn (pop-to-buffer buffer) (selected-window))
                  (clodhopper-api--keep-focus
                   buffer (lambda () (display-buffer buffer))))))
    (mousemacs-tabs-refresh)
    (and (window-live-p window) (eq (window-buffer window) buffer) window)))

(defun clodhopper-api--area-tabs (area)
  "The tabs in AREA, as alists, in tab order."
  (let ((window (if (eq area 'dock)
                    (mousemacs-dock-window)
                  (mousemacs-editor-window))))
    (mapcar
     (lambda (buffer)
       `((name . ,(buffer-name buffer))
         (kind . ,(clodhopper-api--kind buffer))
         ,@(when (buffer-file-name buffer)
             `((file . ,(buffer-file-name buffer))
               (unsaved . ,(if (buffer-modified-p buffer) t :json-false))))
         (visible . ,(if (get-buffer-window buffer) t :json-false))
         (selected . ,(if (eq buffer (window-buffer (selected-window))) t :json-false))))
     (if (window-live-p window)
         (with-selected-window window (mousemacs-tabs))
       ;; the dock is closed: its tabs are still there
       (if (eq area 'dock)
           (mousemacs--dock-buffers)
         (seq-filter (lambda (b) (mousemacs-tab-in-area-p b (selected-window)))
                     (buffer-list)))))))

;;; The operations

(defun clodhopper-api-tabs (_args)
  "The tabs in the editor and the dock, and whether the dock is open."
  `((editor . ,(vconcat (clodhopper-api--area-tabs 'editor)))
    (dock . ,(vconcat (clodhopper-api--area-tabs 'dock)))
    (dock_open . ,(if (mousemacs-dock-window) t :json-false))
    (dock_side . ,(symbol-name mousemacs-dock-side))))

(defun clodhopper-api-open (args)
  "Open :file in the editor, at :line if given; select it if :focus."
  (let* ((file (expand-file-name (plist-get args :file)))
         (line (plist-get args :line))
         (buffer (find-file-noselect file))
         (window (clodhopper-api--show buffer (plist-get args :focus))))
    (when line
      (with-current-buffer buffer
        (goto-char (point-min))
        (forward-line (1- line))
        (when (window-live-p window) (set-window-point window (point)))))
    `((name . ,(buffer-name buffer)))))

(defun clodhopper-api-show (args)
  "Show :text in a read-only tab called :name, replacing what it showed.
In the dock if :dock, else the editor.  :mode is diff, markdown or text."
  (let* ((name (plist-get args :name))
         (buffer (get-buffer-create name))
         (mode (pcase (plist-get args :mode)
                 ("diff" #'diff-mode)
                 ("markdown" (if (fboundp 'markdown-mode) #'markdown-mode #'text-mode))
                 (_ #'text-mode))))
    (with-current-buffer buffer
      (when (and (buffer-file-name) (buffer-modified-p))
        (error "%S is a file with unsaved changes" name))
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (or (plist-get args :text) ""))
        (goto-char (point-min)))
      (funcall mode)
      (setq clodhopper--view t
            mousemacs-buffer-area (if (plist-get args :dock) 'dock 'editor))
      (set-buffer-modified-p nil)
      (read-only-mode 1))
    (clodhopper-api--show buffer (plist-get args :focus))
    `((name . ,(buffer-name buffer)))))

(defun clodhopper-api-terminal (args)
  "Open a terminal tab called :name in the dock, in :dir, and run
:command in it (it stays open afterwards)."
  (let* ((dir (or (plist-get args :dir) (clodhopper--project-dir)))
         (buffer (clodhopper--terminal 'terminal (plist-get args :name)
                                       (clodhopper--shell) (expand-file-name dir)))
         (command (plist-get args :command)))
    (when command
      (clodhopper--when-ready buffer
                              (lambda ()
                                (vterm-send-string command)
                                (vterm-send-return))
                              clodhopper--claude-start-checks))
    (clodhopper-api--show buffer (plist-get args :focus))
    `((name . ,(buffer-name buffer)))))

(defun clodhopper-api-claude (args)
  "Start a Claude Code session in a dock tab called :name.
If :text is given it is pasted in once Claude Code is ready, and sent
only if :enter."
  (clodhopper--check-claude)
  (let ((buffer (clodhopper--make-claude))
        (text (plist-get args :text)))
    (when (plist-get args :name)
      (with-current-buffer buffer (rename-buffer (plist-get args :name) t)))
    (when text
      (clodhopper--when-ready buffer
                              (lambda ()
                                (vterm-send-string text t)
                                (when (plist-get args :enter) (vterm-send-return)))
                              clodhopper--claude-start-checks))
    (clodhopper-api--show buffer (plist-get args :focus))
    `((name . ,(buffer-name buffer)))))

(defun clodhopper-api-send (args)
  "Type :text into the terminal tab :name; press Return if :enter."
  (let ((buffer (clodhopper-api--tab (plist-get args :name))))
    (unless (buffer-local-value 'clodhopper--kind buffer)
      (error "%S isn't a terminal" (plist-get args :name)))
    (with-current-buffer buffer
      (vterm-send-string (or (plist-get args :text) "") t)
      (when (plist-get args :enter) (vterm-send-return)))
    `((name . ,(buffer-name buffer)))))

(defun clodhopper-api-focus (args)
  "Show the tab :name and select it."
  (let ((buffer (clodhopper-api--tab (plist-get args :name))))
    (clodhopper-api--show buffer t)
    `((name . ,(buffer-name buffer)))))

(defun clodhopper-api-close (args)
  "Close the tab :name.  Refuses a file with unsaved changes."
  (let ((buffer (clodhopper-api--tab (plist-get args :name))))
    (when (and (buffer-file-name buffer) (buffer-modified-p buffer))
      (error "%S has unsaved changes: Seamus must save or close it"
             (plist-get args :name)))
    (let ((kill-buffer-query-functions nil))
      (kill-buffer buffer))
    '((closed . t))))

(defun clodhopper-api-move (args)
  "Move the tab :name to :area, \"dock\" or \"editor\".
It is selected there only if :focus."
  (let ((buffer (clodhopper-api--tab (plist-get args :name)))
        (area (intern (plist-get args :area))))
    (unless (memq area '(dock editor))
      (error "Area must be dock or editor, not %S" (plist-get args :area)))
    (if (plist-get args :focus)
        (mousemacs-move-buffer buffer area)
      ;; `mousemacs-move-buffer' selects the tab, as a menu command should
      (clodhopper-api--keep-focus
       buffer (lambda () (mousemacs-move-buffer buffer area))))
    `((name . ,(buffer-name buffer)))))

(defun clodhopper-api-rename (args)
  "Rename the tab :name to :new."
  (let ((buffer (clodhopper-api--tab (plist-get args :name))))
    (when (buffer-file-name buffer)
      (error "%S is a file: its tab has the file's name" (plist-get args :name)))
    (with-current-buffer buffer (rename-buffer (plist-get args :new) t))
    (mousemacs-tabs-refresh)
    `((name . ,(buffer-name buffer)))))

(defun clodhopper-api-dock (args)
  "Do :action to the dock: show, hide, bottom or right."
  (pcase (plist-get args :action)
    ("show" (unless (mousemacs-dock-window) (mousemacs-dock-show)))
    ("hide" (mousemacs-dock-hide))
    ("bottom" (mousemacs-set-dock-side 'bottom))
    ("right" (mousemacs-set-dock-side 'right))
    (other (error "Dock action must be show, hide, bottom or right, not %S" other)))
  `((dock_open . ,(if (mousemacs-dock-window) t :json-false))
    (dock_side . ,(symbol-name mousemacs-dock-side))))

(defun clodhopper-api-message (args)
  "Show :text at the bottom of the frame."
  (message "%s" (plist-get args :text))
  '((shown . t)))

(defun clodhopper-api-eval (args)
  "Evaluate the Lisp in :text; return the printed result."
  `((value . ,(prin1-to-string
               (eval (car (read-from-string
                           (format "(progn %s)" (plist-get args :text))))
                     t)))))

;;; Running requests from `clod'

(defun clodhopper-api--plist (alist)
  "ALIST from JSON as a plist with keyword keys."
  (mapcan (lambda (pair) (list (intern (concat ":" (symbol-name (car pair))))
                               (cdr pair)))
          alist))

(defun clodhopper-api-run (request reply)
  "Run the request in file REQUEST and write the reply to file REPLY.
The request is JSON: {\"op\": OPERATION, ...arguments}.  The reply is
JSON: {\"ok\": true, ...result} or {\"ok\": false, \"error\": MESSAGE}.
Used by `clod'."
  (let ((result
         (condition-case err
             (let* ((json-object-type 'alist)
                    (json-array-type 'list)
                    (json-false nil)
                    (data (json-read-file request))
                    (op (cdr (assq 'op data)))
                    (fn (intern-soft (concat "clodhopper-api-" op))))
               (unless (and op fn (fboundp fn)
                            (not (string-match-p "--" op)))
                 (error "Unknown operation %S" op))
               (cons '(ok . t) (funcall fn (clodhopper-api--plist data))))
           (error `((ok . :json-false) (error . ,(error-message-string err)))))))
    (with-temp-file reply
      (insert (json-encode result) "\n"))
    nil))

(provide 'clodhopper-api)

;;; clodhopper-api.el ends here
