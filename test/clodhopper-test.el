;;; clodhopper-test.el --- ERT tests for Clodhopper  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Loaded by run-tests.el after the full config has been loaded.
;; Claude Code is stood in for by /bin/cat.

;;; Code:

(require 'ert)
(require 'cl-lib)

;;;; Loading

(ert-deftest clodhopper-test-loads-on-mousemacs ()
  "Clodhopper loads on top of Mousemacs as a library."
  (dolist (feature '(mousemacs clodhopper clodhopper-terminal))
    (should (featurep feature)))
  ;; Clodhopper's own custom.el, not Mousemacs's
  (should (equal custom-file (expand-file-name "custom.el" user-emacs-directory)))
  ;; the Mousemacs base is all there
  (should global-tab-line-mode)
  (should (memq 'mousemacs-default custom-enabled-themes)))

(ert-deftest clodhopper-test-menus ()
  "The Clod menu is in the menu bar, and Send to Claude Code is in the Edit menu."
  (should (keymapp (lookup-key global-map [menu-bar clod])))
  (let ((menus (mapcar (lambda (keys) (aref keys 1))
                       (seq-filter (lambda (keys) (eq (aref keys 0) 'menu-bar))
                                   (where-is-internal 'clodhopper-send-to-claude global-map)))))
    (should (memq 'clod menus))
    (should (memq 'edit menus)))
  ;; the chat is gone
  (should-not (fboundp 'clodhopper-ask))
  (should-not (featurep 'gptel)))

;;;; Panels

(defmacro clodhopper-test-with-panel (buffer-name &rest body)
  "Run BODY in a one-window frame, then kill BUFFER-NAME and every
terminal Clodhopper started."
  (declare (indent 1))
  `(save-window-excursion
     (delete-other-windows)
     (set-frame-parameter nil 'mousemacs-dock-size nil)
     (let ((mousemacs-dock-side 'bottom))
       (unwind-protect (progn ,@body)
         (let ((kill-buffer-query-functions nil))
           (dolist (buffer (cons (get-buffer ,buffer-name)
                                 (append (clodhopper--buffers 'claude)
                                         (clodhopper--buffers 'terminal))))
             (when (buffer-live-p buffer)
               (kill-buffer buffer))))
         (when (mousemacs-dock-window) (mousemacs-dock-hide))))))

(ert-deftest clodhopper-test-terminal-toggle ()
  "The terminal opens in the dock, below the file window, and closes again."
  (clodhopper-test-with-panel clodhopper-terminal-buffer
    (let ((explicit-shell-file-name "/bin/sh")
          (file-window (selected-window)))
      (clodhopper-terminal-toggle)
      (let ((window (get-buffer-window clodhopper-terminal-buffer)))
        (should window)
        (should (eq window (selected-window)))
        (should (eq (window-in-direction 'below file-window) window))
        (should (process-live-p (get-buffer-process clodhopper-terminal-buffer))))
      (clodhopper-terminal-toggle)
      (should-not (get-buffer-window clodhopper-terminal-buffer))
      (should (= (length (window-list)) 1)))))

(defmacro clodhopper-test-with-clod (&rest body)
  "Run BODY with a Clod folder holding a workspace and a bench."
  `(let* ((clodhopper-clod-dir
           (file-name-as-directory (make-temp-file "clodhopper-clod" t))))
     (unwind-protect
         (progn
           (make-directory (clodhopper-workspace-dir))
           (make-directory (clodhopper-bench-dir))
           ,@body)
       (delete-directory clodhopper-clod-dir t))))

(ert-deftest clodhopper-test-claude-code-in-workspace ()
  "Claude Code starts in Claude's workspace, wherever you are."
  (clodhopper-test-with-clod
   (clodhopper-test-with-panel clodhopper-claude-buffer
     (let ((clodhopper-claude-program "/bin/cat")
           (default-directory temporary-file-directory))
       (clodhopper-claude-code)
       (with-current-buffer clodhopper-claude-buffer
         (should (equal default-directory (clodhopper-workspace-dir))))))))

(ert-deftest clodhopper-test-show-bench ()
  (clodhopper-test-with-clod
   (let (shown)
     (cl-letf (((symbol-function 'neotree-dir) (lambda (dir) (setq shown dir))))
       (clodhopper-show-bench)
       (should (equal shown (clodhopper-bench-dir)))
       (clodhopper-show-workspace)
       (should (equal shown (clodhopper-workspace-dir))))))
  ;; no Clod folder
  (should-error (clodhopper-show-bench) :type 'user-error))

(ert-deftest clodhopper-test-claude-code-panel ()
  "Without a workspace, Claude Code runs in the current project, in the
dock below the file window."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (default-directory temporary-file-directory)
          (file-window (selected-window)))
      (clodhopper-claude-code)
      (let ((window (get-buffer-window clodhopper-claude-buffer)))
        (should (eq window (mousemacs-dock-window)))
        (should (eq (window-in-direction 'below file-window) window))
        (should (string-match-p "exec /bin/cat\\'"
                                (car (last (process-command
                                            (get-buffer-process clodhopper-claude-buffer))))))
        (with-current-buffer clodhopper-claude-buffer
          (should (equal default-directory temporary-file-directory)))))))

;; The problems from the first try: panels were side windows, so a
;; file could end up in one, and then the window couldn't be split
;; or made the only window.
(ert-deftest clodhopper-test-panel-is-a-normal-window ()
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (let ((window (selected-window)))
        (should-not (window-parameter window 'window-side))
        ;; Split Window works in a panel
        (let ((new (split-window-below)))
          (should (windowp new))
          (delete-window new))
        ;; View Only Current Window works in a panel
        (delete-other-windows)
        (should (equal (list window) (window-list)))))))

;; Every buffer has a tab, so sessions can be managed with the tabs and
;; menus like anything else: Claude Code's are in the dock.
(ert-deftest clodhopper-test-sessions-have-dock-tabs ()
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (file-window (selected-window)))
      (clodhopper-claude-code)
      (let ((claude (current-buffer)))
        (should tab-line-mode)
        (should (memq claude (mousemacs-tabs)))
        ;; the editor's tabs are files
        (with-selected-window file-window
          (should-not (memq claude (mousemacs-tabs))))))))

(ert-deftest clodhopper-test-file-from-dock-opens-in-editor ()
  "A file chosen from the dock opens in the editor, not the dock."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (file-window (selected-window))
          (other (get-buffer-create "clodhopper-test-file")))
      (unwind-protect
          (progn
            (clodhopper-claude-code)
            (let ((dock (selected-window)))
              (switch-to-buffer other)
              (should (eq (window-buffer dock) (get-buffer clodhopper-claude-buffer)))
              (should (eq (window-buffer file-window) other))))
        (kill-buffer other)))))

(ert-deftest clodhopper-test-dock-on-the-right ()
  "With the dock on the right, Claude Code is beside the files."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (mousemacs-dock-side 'right)
          (file-window (selected-window)))
      (clodhopper-claude-code)
      (should (eq (window-in-direction 'right file-window)
                  (get-buffer-window clodhopper-claude-buffer))))))

(ert-deftest clodhopper-test-terminal-copy-paste ()
  "Paste sends text to the program; the mouse stays with Emacs, so
dragging selects text and right-click opens the menu."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      ;; Ctrl-V, Cmd-V and Edit > Paste all end up in `cua-paste'
      (should (eq (key-binding (kbd "C-v")) 'cua-paste))
      (when (featurep 'ns)                ; Cmd-V is only on a Mac
        (should (eq (key-binding [?\s-v]) 'cua-paste)))
      (let (pasted)
        (cl-letf (((symbol-function 'vterm-yank)
                   (lambda (&optional _) (interactive) (setq pasted t))))
          (call-interactively #'cua-paste))
        (should pasted))
      ;; and in a file buffer paste is still a normal paste
      (with-temp-buffer
        (let ((kill-ring (list "hello")) (kill-ring-yank-pointer nil))
          (setq kill-ring-yank-pointer kill-ring)
          (call-interactively #'cua-paste)
          (should (equal (buffer-string) "hello"))))
      ;; dragging selects text, as in a file
      (should (eq (key-binding [down-mouse-1]) 'mouse-drag-region))
      ;; nothing in the terminal takes the right button, so it opens
      ;; the Mousemacs right-click menu, as in a file
      (should-not (local-key-binding [mouse-3]))
      (should-not (minor-mode-key-binding [mouse-3]))
      (should-not (local-key-binding [down-mouse-3]))
      (should-not (minor-mode-key-binding [down-mouse-3])))))

(ert-deftest clodhopper-test-terminal-display ()
  "Terminals have no word wrap, line numbers or file-editing helpers:
word wrap jumbled Claude Code's full-width lines as it redrew."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (dolist (mode clodhopper--not-in-terminals)
        (ert-info ((symbol-name mode) :prefix "mode: ")
          (should-not (and (boundp mode) (symbol-value mode)))))
      (should truncate-lines)
      (should (eq buffer-undo-list t))
      ;; no line-number margin, so the terminal is as wide as the window
      (should (= (vterm--get-margin-width) 0))))
  ;; file buffers keep them
  (with-temp-buffer
    (text-mode)
    (should visual-line-mode)
    (should display-line-numbers)))

(ert-deftest clodhopper-test-ctrl-tab-in-terminal ()
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (should (eq (key-binding [C-tab]) 'tab-line-switch-to-next-tab))
      (should (eq (key-binding [C-S-tab]) 'tab-line-switch-to-prev-tab)))))

(ert-deftest clodhopper-test-panel-closes-with-its-buffer ()
  "Killing a panel's buffer closes the panel instead of leaving it empty."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (should (= (length (window-list)) 2))
      (let ((kill-buffer-query-functions nil))
        (kill-buffer clodhopper-claude-buffer))
      (should (= (length (window-list)) 1)))))

(ert-deftest clodhopper-test-panel-closes-when-program-exits ()
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/usr/bin/true"))
      (clodhopper-claude-code)
      (let ((buffer (get-buffer clodhopper-claude-buffer))
            (deadline (+ (float-time) 5)))
        (while (and (buffer-live-p buffer) (< (float-time) deadline))
          (accept-process-output nil 0.1))
        (should-not (buffer-live-p buffer)))
      ;; its panel closed with it.  (On a first start, vterm's build
      ;; log can pop up in the panel first, so look for Claude Code
      ;; rather than for the panel window.)
      (ert-info ((format "%S" (mapcar (lambda (w) (buffer-name (window-buffer w)))
                                      (window-list)))
                 :prefix "windows: ")
        (should-not (seq-find (lambda (w) (and (window-parameter w 'mousemacs-dock)
                                               (buffer-local-value 'clodhopper--kind
                                                                   (window-buffer w))))
                              (window-list)))))))

(ert-deftest clodhopper-test-panel-hide-when-only-window ()
  "Toggling a panel that fills the frame shows a file buffer instead."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (delete-other-windows)
      (clodhopper-claude-code)
      (should (= (length (window-list)) 1))
      (should-not (eq (window-buffer) (get-buffer clodhopper-claude-buffer))))))

(ert-deftest clodhopper-test-no-beacon-in-terminals ()
  "Beacon's cursor flash kept terminals redrawing nonstop, which could
freeze Emacs on macOS when the toolbar was clicked."
  (should (memq 'vterm-mode beacon-dont-blink-major-modes)))

(ert-deftest clodhopper-test-quiet-native-comp ()
  (should (eq native-comp-async-report-warnings-errors 'silent)))

(ert-deftest clodhopper-test-terminal-gets-ctrl-keys ()
  "Ctrl keys in a terminal go to the program, not the Mousemacs shortcuts."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (dolist (key '("C-a" "C-e" "C-r" "C-k" "C-w" "C-o" "C-f" "C-b" "C-d" "C-n"))
        (ert-info (key :prefix "key: ")
          (should (eq (key-binding (kbd key)) 'vterm--self-insert)))))
    ;; but not in file buffers
    (with-temp-buffer
      (should (eq (key-binding (kbd "C-s")) 'save-buffer)))))

(ert-deftest clodhopper-test-claude-code-missing ()
  (let ((clodhopper-claude-program "no-such-claude-program"))
    (should-error (clodhopper-claude-code) :type 'user-error)))

(ert-deftest clodhopper-test-load-tools ()
  "Claude's tools load from workspace/emacs; a broken one is skipped."
  (clodhopper-test-with-clod
   (let ((dir (clodhopper-tools-dir))
         warnings)
     (make-directory dir)
     (with-temp-file (expand-file-name "a-broken.el" dir) (insert ";;; -*- lexical-binding: t -*-\n(error \"oops\")"))
     (with-temp-file (expand-file-name "b-good.el" dir)
       (insert ";;; -*- lexical-binding: t -*-\n(defvar clodhopper-test-tool-loaded t)"))
     (cl-letf (((symbol-function 'display-warning)
                (lambda (type message &rest _)
                  (when (eq type 'clodhopper) (push message warnings)))))
       (clodhopper-load-tools))
     (should (bound-and-true-p clodhopper-test-tool-loaded))
     (should (= (length warnings) 1))
     (should (string-match-p "a-broken.el.*oops" (car warnings))))))

;;;; Several Claude Code sessions

(ert-deftest clodhopper-test-new-session ()
  "A new session gets its own tab, in the dock."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (let ((first (current-buffer))
            (panel (selected-window)))
        (clodhopper-new-claude-session)
        (let ((second (current-buffer)))
          (should-not (eq first second))
          (should (eq (selected-window) panel))
          (should (eq (window-buffer panel) second))
          (should (= (length (window-list)) 2))
          (should (equal (clodhopper--buffers 'claude) (list second first)))
          (should (memq first (mousemacs-tabs))))))))

(ert-deftest clodhopper-test-renamed-session ()
  "A renamed session is still found: sessions are marked, not named."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (let ((session (current-buffer)))
        (rename-buffer "Claude: website")
        (clodhopper-claude-code)          ; hides it
        (should-not (get-buffer-window session))
        (clodhopper-claude-code)          ; shows the same one again
        (should (eq (window-buffer) session))
        (should (equal (clodhopper--buffers 'claude) (list session)))))))

(ert-deftest clodhopper-test-send-picks-session ()
  "Send to Claude Code goes to the session on screen, or else the
last one used."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (file-window (selected-window))
          sent-to)
      (clodhopper-claude-code)
      (let ((first (current-buffer)))
        (clodhopper-new-claude-session)
        (let ((second (current-buffer)))
          ;; show the first one again
          (switch-to-buffer first)
          (cl-letf (((symbol-function 'clodhopper--paste)
                     (lambda (buffer &rest _) (setq sent-to buffer))))
            (select-window file-window)
            (with-temp-buffer
              (insert "x")
              (transient-mark-mode 1)
              (set-mark (point-min))
              (goto-char (point-max))
              (activate-mark)
              (clodhopper-send-to-claude))
            (should (eq sent-to first))
            ;; none on screen: the last one used
            (clodhopper--hide first)
            (with-current-buffer second (bury-buffer))
            (with-temp-buffer
              (insert "x")
              (transient-mark-mode 1)
              (set-mark (point-min))
              (goto-char (point-max))
              (activate-mark)
              (clodhopper-send-to-claude))
            (should (eq sent-to first))))))))

;;;; Send to Claude Code

(defmacro clodhopper-test-with-selection (file text &rest body)
  "Run BODY in a buffer visiting FILE holding TEXT, all selected."
  (declare (indent 2))
  `(let ((buffer (find-file-noselect ,file)))
     (unwind-protect
         (with-current-buffer buffer
           (erase-buffer)
           (insert ,text)
           (transient-mark-mode 1)
           (set-mark (point-min))
           (goto-char (point-max))
           (activate-mark)
           ,@body)
       (with-current-buffer buffer (set-buffer-modified-p nil))
       (kill-buffer buffer))))

(ert-deftest clodhopper-test-send-selection ()
  "The selection is pasted into Claude Code, with where it came from."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let* ((clodhopper-claude-program "/bin/cat")
           (dir (file-name-as-directory (make-temp-file "clodhopper-project" t)))
           (default-directory dir))
      (clodhopper-test-with-selection (expand-file-name "foo.el" dir)
          "(defun foo ()\n  42)\n"
        (let ((file-window (selected-window))
              sent)
          (cl-letf (((symbol-function 'clodhopper--ready-p) #'always)
                    ((symbol-function 'vterm-send-string)
                     (lambda (string &optional _paste) (setq sent string))))
            (clodhopper-send-to-claude))
          (should-not (region-active-p))
          (let ((dock (get-buffer-window clodhopper-claude-buffer)))
            (should (eq (window-in-direction 'below file-window) dock))
            (should (eq (selected-window) dock)))
          (should (equal sent
                         (format "From %s, lines 1-2:\n```\n(defun foo ()\n  42)\n```\n"
                                 (abbreviate-file-name
                                  (expand-file-name "foo.el" dir))))))))))

(ert-deftest clodhopper-test-send-uses-bracketed-paste ()
  "The text is pasted, not typed, so its newlines don't send the message."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          sent)
      (clodhopper-claude-code)
      (let ((terminal-buffer (current-buffer)))
        (cl-letf (((symbol-function 'clodhopper--ready-p) #'always)
                  ((symbol-function 'vterm-send-string)
                   (lambda (string &optional paste)
                     (setq sent (list (current-buffer) string paste)))))
          (with-temp-buffer
            (insert "x = 1")
            (transient-mark-mode 1)
            (set-mark (point-min))
            (goto-char (point-max))
            (activate-mark)
            (clodhopper-send-to-claude))
          (should (equal sent (list terminal-buffer "```\nx = 1\n```\n" t))))))))

(ert-deftest clodhopper-test-ready-to-paste ()
  "A new session is ready once its screen settles; one that has been
running a while is ready straight away, even while busy."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (let ((buffer (current-buffer))
            (inhibit-read-only t))
        (insert "Claude Code")
        (should-not (clodhopper--ready-p buffer)) ; just changed
        (setq clodhopper--last-change (cons (buffer-modified-tick) (- (float-time) 2)))
        (should (clodhopper--ready-p buffer))     ; settled
        (insert " is busy")
        (should-not (clodhopper--ready-p buffer))
        (setq clodhopper--started (- (float-time) 60))
        (should (clodhopper--ready-p buffer))))))  ; running a while

(ert-deftest clodhopper-test-send-waits-for-trust ()
  "While Claude Code asks whether to trust the folder, the selection
waits; if it never gets an answer, the selection is copied instead."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (kill-ring nil)
          sent)
      (clodhopper-claude-code)
      (let ((buffer (current-buffer))
            (inhibit-read-only t))
        (setq clodhopper--started (- (float-time) 60))
        (insert "Is this a project you trust?  Yes, I trust this folder")
        (should-not (clodhopper--ready-p buffer))
        (cl-letf (((symbol-function 'vterm-send-string)
                   (lambda (string &optional _paste) (setq sent string))))
          (clodhopper--paste buffer "x" 0)
          (should-not sent)
          (should (equal (car kill-ring) "x"))
          ;; once answered, it pastes
          (erase-buffer)
          (insert "Claude Code")
          (clodhopper--paste buffer "y" 0)
          (should (equal sent "y")))))))

(ert-deftest clodhopper-test-send-needs-selection ()
  (with-temp-buffer
    (should-error (clodhopper-send-to-claude) :type 'user-error)))

;;;; Scripting: clodhopper-api and the clod command

(defun clodhopper-test-api (op &rest args)
  "Run operation OP with ARGS (a plist) through `clodhopper-api-run',
as `clod' does; return the reply as an alist."
  (let ((request (make-temp-file "clod-req" nil ".json"))
        (reply (make-temp-file "clod-rep" nil ".json")))
    (unwind-protect
        (progn
          (with-temp-file request
            (insert (json-encode
                     (cons (cons 'op op)
                           (cl-loop for (k v) on args by #'cddr
                                    collect (cons (intern (substring (symbol-name k) 1)) v))))))
          (clodhopper-api-run request reply)
          (let ((json-object-type 'alist) (json-array-type 'list) (json-false nil))
            (json-read-file reply)))
      (delete-file request)
      (delete-file reply))))

(defmacro clodhopper-test-with-api (&rest body)
  "Run BODY in a one-window frame; afterwards kill the tabs it made
(named \"clod-test...\") and close the dock."
  `(clodhopper-test-with-panel "clod-test"
     (unwind-protect (progn ,@body)
       (dolist (b (buffer-list))
         (when (string-prefix-p "clod-test" (buffer-name b))
           (with-current-buffer b (set-buffer-modified-p nil))
           (let ((kill-buffer-query-functions nil)) (kill-buffer b)))))))

(ert-deftest clodhopper-test-api-show ()
  "show puts text in a read-only tab, in the editor or the dock."
  (clodhopper-test-with-api
   (let ((file-window (selected-window)))
     (should (equal (alist-get 'ok (clodhopper-test-api "show" :name "clod-test-notes"
                                                        :text "hello" :mode "markdown"))
                    t))
     (with-current-buffer "clod-test-notes"
       (should buffer-read-only)
       (should (equal (buffer-string) "hello")))
     (should (eq (window-buffer file-window) (get-buffer "clod-test-notes")))
     (should (eq (selected-window) file-window))   ; no focus asked for
     ;; again: replaces the text
     (clodhopper-test-api "show" :name "clod-test-notes" :text "bye")
     (with-current-buffer "clod-test-notes" (should (equal (buffer-string) "bye")))
     ;; a diff, in the dock
     (clodhopper-test-api "show" :name "clod-test-diff" :text "--- a\n+++ b\n" :mode "diff" :dock t)
     (should (eq (window-buffer (mousemacs-dock-window)) (get-buffer "clod-test-diff")))
     (with-current-buffer "clod-test-diff" (should (derived-mode-p 'diff-mode))))))

(ert-deftest clodhopper-test-api-open ()
  (clodhopper-test-with-api
   (let ((file (make-temp-file "clod-test" nil ".txt" "one\ntwo\nthree\n"))
         (file-window (selected-window)))
     (unwind-protect
         (let ((reply (clodhopper-test-api "open" :file file :line 3)))
           (should (equal (alist-get 'ok reply) t))
           (let ((buffer (get-file-buffer file)))
             (should (eq (window-buffer file-window) buffer))
             (with-current-buffer buffer
               (should (= (line-number-at-pos (window-point file-window)) 3)))))
       (delete-file file)))))

(ert-deftest clodhopper-test-api-tabs ()
  (clodhopper-test-with-api
   (clodhopper-test-api "show" :name "clod-test-view" :text "x")
   (clodhopper-test-api "show" :name "clod-test-out" :text "x" :dock t)
   (let* ((reply (clodhopper-test-api "tabs"))
          (names (lambda (area) (mapcar (lambda (tab) (alist-get 'name tab))
                                        (alist-get area reply)))))
     (should (member "clod-test-view" (funcall names 'editor)))
     (should (member "clod-test-out" (funcall names 'dock)))
     (should-not (member "clod-test-out" (funcall names 'editor)))
     (should (equal (alist-get 'dock_open reply) t))
     (should (equal (alist-get 'kind (seq-find (lambda (tab) (equal (alist-get 'name tab) "clod-test-view"))
                                               (alist-get 'editor reply)))
                    "view")))))

(ert-deftest clodhopper-test-api-terminal ()
  "terminal opens a dock tab and runs a command in it, leaving it open."
  (clodhopper-test-with-api
   (let ((explicit-shell-file-name "/bin/sh")
         (clodhopper--claude-start-checks 50))
     (clodhopper-test-api "terminal" :name "clod-test-term" :command "echo clod-$((40+2))")
     (let ((buffer (get-buffer "clod-test-term"))
           (deadline (+ (float-time) 8)))
       (should (eq (window-buffer (mousemacs-dock-window)) buffer))
       (should (eq (buffer-local-value 'clodhopper--kind buffer) 'terminal))
       (while (and (< (float-time) deadline)
                   (not (string-match-p "clod-42" (with-current-buffer buffer (buffer-string)))))
         (accept-process-output nil 0.1))
       (should (string-match-p "clod-42" (with-current-buffer buffer (buffer-string))))
       (should (process-live-p (get-buffer-process buffer)))))))

(ert-deftest clodhopper-test-api-tab-actions ()
  "rename, move, focus and close; close refuses unsaved files."
  (clodhopper-test-with-api
   (let ((file-window (selected-window)))
     (clodhopper-test-api "show" :name "clod-test-a" :text "x")
     (should (equal (alist-get 'name (clodhopper-test-api "rename" :name "clod-test-a" :new "clod-test-b"))
                    "clod-test-b"))
     (clodhopper-test-api "move" :name "clod-test-b" :area "dock")
     (should (eq (window-buffer (mousemacs-dock-window)) (get-buffer "clod-test-b")))
     (clodhopper-test-api "focus" :name "clod-test-b")
     (should (eq (selected-window) (mousemacs-dock-window)))
     (clodhopper-test-api "close" :name "clod-test-b")
     (should-not (get-buffer "clod-test-b"))
     ;; a file with unsaved changes is never closed
     (let ((buffer (get-buffer-create "clod-test-unsaved")))
       (with-current-buffer buffer
         (setq buffer-file-name (expand-file-name "clod-test-unsaved" temporary-file-directory))
         (insert "work")
         (set-buffer-modified-p t))
       (let ((reply (clodhopper-test-api "close" :name "clod-test-unsaved")))
         (should-not (alist-get 'ok reply))
         (should (string-match-p "unsaved" (alist-get 'error reply))))
       (should (buffer-live-p buffer))
       (with-current-buffer buffer (setq buffer-file-name nil)))
     ;; unknown tabs and operations are refused, not errors in Emacs
     (should-not (alist-get 'ok (clodhopper-test-api "focus" :name "clod-test-nope")))
     (should-not (alist-get 'ok (clodhopper-test-api "frobnicate")))
     (should-not (alist-get 'ok (clodhopper-test-api "-run"))))))

(ert-deftest clodhopper-test-api-keeps-focus ()
  "Without :focus, nothing takes the keyboard from the caller: a session
typing in the dock keeps its window, selected and showing it."
  (clodhopper-test-with-api
   (let ((session (get-buffer-create "clod-test-session")))
     (with-current-buffer session (setq mousemacs-buffer-area 'dock))
     (pop-to-buffer session)
     (let ((dock (selected-window)))
       (should (eq dock (mousemacs-dock-window)))
       (cl-flet ((still-typing ()
                   (should (eq (selected-window) dock))
                   (should (eq (window-buffer dock) session))))
         (clodhopper-test-api "show" :name "clod-test-view" :text "x")
         (still-typing)
         (clodhopper-test-api "move" :name "clod-test-view" :area "dock")
         (still-typing)
         (should (memq (get-buffer "clod-test-view") (mousemacs--dock-buffers)))
         ;; moving to the editor shows it there, unselected
         (clodhopper-test-api "move" :name "clod-test-view" :area "editor")
         (still-typing)
         (should (get-buffer-window "clod-test-view"))
         ;; a dock view becomes a tab in the dock, not the session's window
         (clodhopper-test-api "show" :name "clod-test-log" :text "y" :dock t)
         (still-typing)
         (should (memq (get-buffer "clod-test-log") (mousemacs--dock-buffers)))
         ;; with :focus it is selected, as before
         (clodhopper-test-api "move" :name "clod-test-view" :area "dock" :focus t)
         (should (eq (window-buffer (selected-window)) (get-buffer "clod-test-view"))))))))

(ert-deftest clodhopper-test-api-dock-and-eval ()
  (clodhopper-test-with-api
   (clodhopper-test-api "show" :name "clod-test-out" :text "x" :dock t)
   (clodhopper-test-api "dock" :action "hide")
   (should-not (mousemacs-dock-window))
   (clodhopper-test-api "dock" :action "show")
   (should (mousemacs-dock-window))
   (should (equal (alist-get 'value (clodhopper-test-api "eval" :text "(+ 1 2)")) "3"))))

(ert-deftest clodhopper-test-terminals-know-clod ()
  "Terminals have clod on their PATH, and the address of this Emacs."
  (let ((env (clodhopper--terminal-environment)))
    (should (string-prefix-p (concat "PATH=" clodhopper-bin-dir)
                             (seq-find (lambda (v) (string-prefix-p "PATH=" v)) env)))
    (should (file-executable-p (expand-file-name "clod" clodhopper-bin-dir)))
    (should (member "CLODHOPPER=1" env))))

(ert-deftest clodhopper-test-clod-command ()
  "The clod command talks to this Emacs through emacsclient."
  (unless (bound-and-true-p server-process) (server-start))
  (let* ((process-environment
          (cons (concat "EMACS_SOCKET_NAME=" (expand-file-name server-name server-socket-dir))
                process-environment))
         (output (generate-new-buffer " clod-output"))
         (proc (make-process :name "clod" :buffer output
                             :command (list (expand-file-name "clod" clodhopper-bin-dir)
                                            "eval")
                             :connection-type 'pipe :sentinel #'ignore)))
    (unwind-protect
        (progn
          (process-send-string proc "(+ 40 2)")
          (process-send-eof proc)
          (let ((deadline (+ (float-time) 15)))
            (while (and (process-live-p proc) (< (float-time) deadline))
              (accept-process-output proc 0.1)))
          (should (eq (process-exit-status proc) 0))
          (should (equal (string-trim (with-current-buffer output (buffer-string))) "42")))
      (kill-buffer output))))

;;;; Byte compilation

(ert-deftest clodhopper-test-byte-compile ()
  "All Clodhopper files byte-compile without errors."
  (let ((byte-compile-dest-file-function
         (lambda (_) (make-temp-file "clodhopper-test" nil ".elc")))
        (byte-compile-log-warning-function #'ignore))
    (dolist (file (directory-files
                   (expand-file-name "clodhopper" user-emacs-directory) t "\\.el\\'"))
      (ert-info ((format "compiling %s" (file-name-nondirectory file)))
        (should (byte-compile-file file))))))

;;; clodhopper-test.el ends here
