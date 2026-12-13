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
  (should (memq 'clodhopper-terminal custom-enabled-themes)))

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

(defvar clodhopper-test-claude
  (let ((file (make-temp-file "clod-claude")))
    (with-temp-file file (insert "#!/bin/sh\nexec cat\n"))
    (set-file-modes file #o755)
    file)
  "A stand-in for Claude Code: cat, ignoring its arguments, so it keeps
running.")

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
        ;; named after its tab
        (should (string-match-p (concat "exec /bin/cat --name "
                                        (regexp-quote (shell-quote-argument clodhopper-claude-buffer)))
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

;;;; Ask the Clod

(ert-deftest clodhopper-test-ask-menu ()
  "Ask the Clod is a submenu of the right-click (Edit) menu and the Clod
menu, with the ready-made questions, Send and Paste Image in it."
  (dolist (menu '(edit clod))
    (dolist (command '(clodhopper-ask-explain clodhopper-ask-fix
                       clodhopper-send-to-claude clodhopper-paste-image))
      (should (seq-find (lambda (keys)
                          (and (eq (aref keys 0) 'menu-bar)
                               (eq (aref keys 1) menu)
                               (> (length keys) 3)))
                        (where-is-internal command global-map)))))
  ;; nothing loose in the right-click menu
  (should-not (lookup-key global-map [menu-bar edit Send\ to\ Claude\ Code])))

(ert-deftest clodhopper-test-ask-sends-question ()
  "A ready-made question goes first, then the selection, and Return is
pressed to send it; Ask My Own Question doesn't press Return."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          sent returns)
      (clodhopper-claude-code)
      (cl-letf (((symbol-function 'clodhopper--ready-p) #'always)
                ((symbol-function 'vterm-send-string)
                 (lambda (string &optional _paste) (setq sent string)))
                ((symbol-function 'vterm-send-return)
                 (lambda () (push (current-buffer) returns)))
                ((symbol-function 'run-at-time)
                 (lambda (_time _repeat function &rest args)
                   (apply function args))))
        (with-temp-buffer
          (insert "x = 1")
          (transient-mark-mode 1)
          (set-mark (point-min))
          (goto-char (point-max))
          (activate-mark)
          (clodhopper-ask-explain))
        (should (string-prefix-p "Explain what this does" sent))
        (should (string-suffix-p "\n\n```\nx = 1\n```\n" sent))
        (should (equal returns (list (get-buffer clodhopper-claude-buffer))))
        (setq returns nil)
        (with-temp-buffer
          (insert "y")
          (transient-mark-mode 1)
          (set-mark (point-min))
          (goto-char (point-max))
          (activate-mark)
          (clodhopper-send-to-claude))
        (should (equal sent "```\ny\n```\n"))
        (should-not returns)))))

(ert-deftest clodhopper-test-ask-needs-selection ()
  (with-temp-buffer
    (should-error (clodhopper-ask-explain) :type 'user-error)))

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

;;;; The API's rules, enforced (from the review)

(defun clodhopper-test-untitled (name text)
  "An unsaved Untitled-like buffer NAME holding TEXT."
  (with-current-buffer (get-buffer-create name)
    (insert text)
    (setq buffer-offer-save t)
    (set-buffer-modified-p t)
    (current-buffer)))

(ert-deftest clodhopper-test-api-show-only-replaces-views ()
  "show never overwrites a tab it didn't make: Untitled work, a file,
or a Claude session."
  (clodhopper-test-with-api
   (let ((notes (clodhopper-test-untitled "clod-test-notes" "precious notes")))
     (let ((reply (clodhopper-test-api "show" :name "clod-test-notes" :text "x")))
       (should-not (alist-get 'ok reply)))
     (with-current-buffer notes
       (should (equal (buffer-string) "precious notes"))
       (should (buffer-modified-p))
       (should-not buffer-read-only))
     ;; its own views it does replace
     (clodhopper-test-api "show" :name "clod-test-view" :text "a")
     (should (alist-get 'ok (clodhopper-test-api "show" :name "clod-test-view" :text "b")))
     (with-current-buffer notes (set-buffer-modified-p nil)))))

(ert-deftest clodhopper-test-api-close-keeps-work ()
  "close never closes unsaved Untitled work, and closes running
terminals only with force."
  (clodhopper-test-with-api
   (let ((notes (clodhopper-test-untitled "clod-test-notes" "precious notes"))
         (explicit-shell-file-name "/bin/sh"))
     (should-not (alist-get 'ok (clodhopper-test-api "close" :name "clod-test-notes")))
     (should (buffer-live-p notes))
     (with-current-buffer notes (set-buffer-modified-p nil))
     (clodhopper-test-api "terminal" :name "clod-test-term")
     (let ((reply (clodhopper-test-api "close" :name "clod-test-term")))
       (should-not (alist-get 'ok reply))
       (should (string-match-p "running" (alist-get 'error reply))))
     (should (get-buffer "clod-test-term"))
     (should (alist-get 'ok (clodhopper-test-api "close" :name "clod-test-term" :force t)))
     (should-not (get-buffer "clod-test-term")))))

(ert-deftest clodhopper-test-api-never-asks ()
  "Anything that would ask a question fails instead of hanging clod."
  (let ((reply (clodhopper-test-api "eval" :text "(y-or-n-p \"Really? \")")))
    (should-not (alist-get 'ok reply))
    (should (string-match-p "question" (alist-get 'error reply))))
  ;; open doesn't stop to ask about a large file
  (clodhopper-test-with-api
   (let ((file (make-temp-file "clod-test" nil ".txt" (make-string 5000 ?x)))
         (large-file-warning-threshold 100))
     (unwind-protect
         (should (alist-get 'ok (clodhopper-test-api "open" :file file)))
       (let ((b (get-file-buffer file))) (when b (kill-buffer b)))
       (delete-file file)))))

(ert-deftest clodhopper-test-api-eval-forms ()
  "eval reads every form properly: comments, several forms, mistakes."
  (should (equal (alist-get 'value (clodhopper-test-api "eval" :text "(+ 1 2) ; sum")) "3"))
  (should (equal (alist-get 'value (clodhopper-test-api
                                    "eval" :text "(defvar clod-test-x 1)\n(setq clod-test-x (+ clod-test-x 1))"))
                 "2"))
  ;; a stray paren is an error, not silently ignored code
  (should-not (alist-get 'ok (clodhopper-test-api "eval" :text "1) (setq clod-test-x 5)")))
  (should (equal clod-test-x 2)))

(ert-deftest clodhopper-test-api-read-and-selection ()
  (clodhopper-test-with-api
   (let ((notes (clodhopper-test-untitled "clod-test-notes" "line one\nline two\nline three\n")))
     (should (equal (alist-get 'text (clodhopper-test-api "read" :name "clod-test-notes"))
                    "line one\nline two\nline three\n"))
     ;; the user is looking at it, with "line two" selected
     (switch-to-buffer notes)
     (transient-mark-mode 1)
     (goto-char (point-min)) (forward-line 1)
     (set-mark (point))
     (end-of-line)
     (activate-mark)
     (let ((reply (clodhopper-test-api "selection")))
       (should (equal (alist-get 'tab reply) "clod-test-notes"))
       (should (equal (alist-get 'selection reply) "line two"))
       (should (equal (alist-get 'start_line reply) 2)))
     (deactivate-mark)
     (should-not (alist-get 'selection (clodhopper-test-api "selection")))
     (with-current-buffer notes (set-buffer-modified-p nil)))))

(ert-deftest clodhopper-test-api-terminal-bad-dir ()
  (clodhopper-test-with-api
   (let ((reply (clodhopper-test-api "terminal" :name "clod-test-term" :dir "/no/such/dir")))
     (should-not (alist-get 'ok reply))
     (should-not (get-buffer "clod-test-term")))))

(ert-deftest clodhopper-test-trust-check-on-screen-only ()
  "\"trust this folder\" far up in the session's history doesn't block
pasting forever; only on the screen now."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (let ((inhibit-read-only t))
        (setq clodhopper--started (- (float-time) 60))
        (insert "Do you trust this folder?\n")
        (should-not (clodhopper--ready-p (current-buffer)))
        (insert (make-string 300 ?\n) "Claude Code")
        (should (clodhopper--ready-p (current-buffer)))))))

(ert-deftest clodhopper-test-hide-keeps-other-dock-tabs ()
  "Hiding Claude shows the dock's other tabs instead of closing the dock."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (log (get-buffer-create "*Warnings*")))
      (display-buffer log)
      (clodhopper-claude-code)
      (clodhopper-claude-code)          ; hide Claude
      (should (mousemacs-dock-window))
      (should (eq (window-buffer (mousemacs-dock-window)) log))
      (kill-buffer log))))

(ert-deftest clodhopper-test-interrupt-and-close-session ()
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          interrupted)
      (clodhopper-claude-code)
      (let ((session (current-buffer)))
        (cl-letf (((symbol-function 'vterm-send-escape)
                   (lambda () (setq interrupted (current-buffer)))))
          (clodhopper-interrupt-claude))
        (should (eq interrupted session))
        (cl-letf (((symbol-function 'y-or-n-p) #'always))
          (clodhopper-close-claude-session))
        (should-not (buffer-live-p session))))))

(ert-deftest clodhopper-test-tools-can-be-skipped ()
  "Claude's tools can be kept from loading at start-up."
  (clodhopper-test-with-clod
   (let ((dir (clodhopper-tools-dir)))
     (make-directory dir)
     (with-temp-file (expand-file-name "t.el" dir)
       (insert ";;; -*- lexical-binding: t -*-\n(defvar clodhopper-test-skip-loaded t)"))
     (let ((process-environment (cons "CLODHOPPER_NO_TOOLS=1" process-environment)))
       (clodhopper-load-tools t))
     (should-not (boundp 'clodhopper-test-skip-loaded))
     (let ((clodhopper-load-claude-tools nil))
       (clodhopper-load-tools t))
     (should-not (boundp 'clodhopper-test-skip-loaded))
     (clodhopper-load-tools t)
     (should (boundp 'clodhopper-test-skip-loaded)))))

(ert-deftest clodhopper-test-terminals-reach-this-emacs ()
  "Terminals get this Emacs's server address, and its own emacsclient."
  (let ((env (clodhopper--terminal-environment)))
    (should (bound-and-true-p server-process))
    (should (member (concat "EMACS_SOCKET_NAME=" (expand-file-name server-name server-socket-dir))
                    env))
    (when (clodhopper--emacsclient)
      (should (member (concat "CLODHOPPER_EMACSCLIENT=" (clodhopper--emacsclient)) env)))))

;;;; Sessions: markers, reopening, images

(ert-deftest clodhopper-test-attention-marker ()
  "A session that needs you while you look elsewhere gets a marker on
its tab, until you look at it."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (clodhopper-sessions-file (make-temp-file "clod-sessions" nil ".eld"))
          (file-window (selected-window)))
      (clodhopper-claude-code)
      (let ((session (current-buffer))
            (id (buffer-local-value 'clodhopper--id (current-buffer))))
        (should id)
        (select-window file-window)            ; looking elsewhere
        (clodhopper-test-api "hook" :session id :event "Notification" :claude_id "abc-123")
        (should (eq (buffer-local-value 'clodhopper--attention session) 'waiting))
        (should (equal (buffer-local-value 'clodhopper--claude-id session) "abc-123"))
        (should (string-match-p "●" (mousemacs-tab-name session)))
        ;; a new prompt clears it
        (clodhopper-session-event id "UserPromptSubmit")
        (should-not (buffer-local-value 'clodhopper--attention session))
        ;; finished: marked; looking at it clears it
        (clodhopper-session-event id "Stop")
        (should (eq (buffer-local-value 'clodhopper--attention session) 'done))
        (select-window (get-buffer-window session))
        (clodhopper--clear-attention)
        (should-not (buffer-local-value 'clodhopper--attention session))
        (should-not (string-match-p "●" (mousemacs-tab-name session)))
        ;; no marker if you're already looking at it
        (clodhopper-session-event id "Stop")
        (should-not (buffer-local-value 'clodhopper--attention session)))
      (delete-file clodhopper-sessions-file))))

(ert-deftest clodhopper-test-sessions-remembered-and-reopened ()
  "Open sessions are remembered, and reopened (claude --resume) as dock
tabs with their names, without opening the dock."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (clodhopper-sessions-file (make-temp-file "clod-sessions" nil ".eld")))
      (clodhopper-claude-code)
      (rename-buffer "Claude: web")
      (clodhopper-session-event clodhopper--id "SessionStart" "id-web")
      ;; not remembered until it has a conversation (nothing to resume)
      (should-not (clodhopper--saved-sessions))
      (clodhopper-session-event clodhopper--id "UserPromptSubmit" "id-web")
      (let ((saved (clodhopper--saved-sessions)))
        (should (equal (mapcar (lambda (s) (plist-get s :name)) saved) '("Claude: web")))
        (should (equal (plist-get (car saved) :id) "id-web")))
      ;; Emacs restarts: no sessions open, then they're reopened
      (let ((kill-buffer-query-functions nil))
        (kill-buffer "Claude: web"))
      (with-temp-file clodhopper-sessions-file
        (prin1 '((:name "Claude: web" :id "id-web" :dir "/tmp/")
                 (:name "Claude: bad" :id "x; rm -rf ~" :dir "/tmp/"))
               (current-buffer)))
      (when (mousemacs-dock-window) (mousemacs-dock-hide))
      (let (started)
        (cl-letf (((symbol-function 'clodhopper--terminal)
                   (lambda (kind name program &optional dir)
                     (push (list kind name program dir) started)
                     (with-current-buffer (generate-new-buffer name)
                       (setq clodhopper--kind kind
                             mousemacs-buffer-area 'dock) ; as the real one does
                       (current-buffer)))))
          (clodhopper-reopen-sessions))
        ;; only the safe id; the odd one is skipped
        (should (equal started `((claude "Claude: web"
                                         ,(concat "/bin/cat --resume id-web --name "
                                                  (shell-quote-argument "Claude: web"))
                                         "/tmp/"))))
        (should-not (mousemacs-dock-window))
        (should (memq (get-buffer "Claude: web") (mousemacs--dock-buffers)))
        (kill-buffer "Claude: web"))
      (delete-file clodhopper-sessions-file))))

(ert-deftest clodhopper-test-reopen-skips-sessions-running-elsewhere ()
  "A saved session that agent view says is already running (another
Emacs, a terminal, the background) isn't reopened."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (clodhopper-sessions-file (make-temp-file "clod-sessions" nil ".eld"))
          started)
      (with-temp-file clodhopper-sessions-file
        (prin1 '((:name "Claude: web" :id "id-web" :dir "/tmp/")
                 (:name "Claude: docs" :id "id-docs" :dir "/tmp/"))
               (current-buffer)))
      (cl-letf (((symbol-function 'clodhopper--running-claude-ids)
                 (lambda () '("id-docs" "id-other")))
                ((symbol-function 'clodhopper--terminal)
                 (lambda (kind name _program &optional _dir)
                   (push name started)
                   (with-current-buffer (generate-new-buffer name)
                     (setq clodhopper--kind kind mousemacs-buffer-area 'dock)
                     (current-buffer)))))
        (clodhopper-reopen-sessions)
        (should (equal started '("Claude: web")))
        (should (equal (buffer-local-value 'clodhopper--claude-name (get-buffer "Claude: web"))
                       "Claude: web"))
        ;; if agent view can't be read, everything is reopened
        (kill-buffer "Claude: web")
        (setq started nil)
        (cl-letf (((symbol-function 'clodhopper--running-claude-ids) (lambda () 'unknown)))
          (clodhopper-reopen-sessions))
        (should (equal (sort started #'string<) '("Claude: docs" "Claude: web")))
        (mapc #'kill-buffer (list "Claude: web" "Claude: docs")))
      (delete-file clodhopper-sessions-file))))

(ert-deftest clodhopper-test-running-claude-ids ()
  "The running sessions' ids are read from `claude agents --json'."
  (let* ((dir (make-temp-file "clod-agents" t))
         (fake (expand-file-name "claude" dir))
         (clodhopper-claude-program fake))
    (unwind-protect
        (progn
          (with-temp-file fake
            (insert "#!/bin/sh\necho '[{\"kind\":\"interactive\",\"sessionId\":\"a-1\"},"
                    "{\"kind\":\"background\",\"sessionId\":\"b-2\"},{\"kind\":\"x\"}]'\n"))
          (set-file-modes fake #o755)
          (should (equal (clodhopper--running-claude-ids) '("a-1" "b-2")))
          (with-temp-file fake (insert "#!/bin/sh\necho []\n"))
          (should (equal (clodhopper--running-claude-ids) nil))
          (with-temp-file fake (insert "#!/bin/sh\nexit 1\n"))
          (should (eq (clodhopper--running-claude-ids) 'unknown)))
      (delete-directory dir t))))

(ert-deftest clodhopper-test-new-sessions-named-after-tab ()
  "Claude Code gets the tab's name, so agent view and the tab agree."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          commands)
      (cl-letf (((symbol-function 'clodhopper--terminal)
                 (lambda (kind name program &optional _dir)
                   (push program commands)
                   (with-current-buffer (generate-new-buffer name)
                     (setq clodhopper--kind kind)
                     (current-buffer)))))
        (let ((first (clodhopper--make-claude))
              (second (clodhopper--make-claude)))
          (should (equal (buffer-local-value 'clodhopper--claude-name first) "Claude Code"))
          (should (equal (buffer-local-value 'clodhopper--claude-name second) "Claude Code<2>"))
          (should (string-match-p (regexp-quote (concat "--name " (shell-quote-argument "Claude Code<2>")))
                                  (car commands))))))))

(ert-deftest clodhopper-test-renamed-tab-renames-session ()
  "Renaming a session's tab types /rename into it, but only when its
prompt is empty: idle, with nothing typed since it was last sent."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let* ((clodhopper-claude-program clodhopper-test-claude)
           (clodhopper-sessions-file (make-temp-file "clod-sessions" nil ".eld"))
           sent)
      (unwind-protect
          (cl-letf (((symbol-function 'clodhopper--ready-p) #'always)
                    ((symbol-function 'vterm-send-string)
                     (lambda (text &rest _) (push text sent)))
                    ((symbol-function 'vterm-send-return) #'ignore))
            (let* ((session (clodhopper--make-claude))
                   (id (buffer-local-value 'clodhopper--id session)))
              (clodhopper-session-event id "SessionStart" "id-1")
              ;; working: not now
              (clodhopper-session-event id "UserPromptSubmit" "id-1")
              (with-current-buffer session (rename-buffer "Claude: web"))
              (clodhopper--sync-name session)
              (should-not sent)
              ;; the user types a draft while it works: not after the turn either
              (with-current-buffer session
                (clodhopper--note-typing nil "a"))
              (clodhopper-session-event id "Stop" "id-1")
              (should-not sent)
              ;; after the next turn, with an empty prompt: renamed
              (clodhopper-session-event id "UserPromptSubmit" "id-1")
              (clodhopper-session-event id "Stop" "id-1")
              (should (equal sent '("/rename Claude: web")))
              (should (equal (buffer-local-value 'clodhopper--claude-name session) "Claude: web"))
              ;; once only
              (clodhopper--sync-name session)
              (should (= (length sent) 1))
              ;; idle and untouched: renamed at once
              (with-current-buffer session (rename-buffer "Claude: docs"))
              (clodhopper--sync-name session)
              (should (equal (car sent) "/rename Claude: docs"))))
        (delete-file clodhopper-sessions-file)))))

(ert-deftest clodhopper-test-clod-hook-is-quiet-outside-clodhopper ()
  "clod hook does nothing, silently and successfully, outside a
Clodhopper terminal, so Claude Code's hooks never fail."
  (let ((process-environment (cons "CLODHOPPER_SESSION" process-environment)))
    (with-temp-buffer
      (should (eq 0 (call-process (expand-file-name "clod" clodhopper-bin-dir)
                                  nil t nil "hook" "Stop")))
      (should (equal (buffer-string) "")))))

(ert-deftest clodhopper-test-paste-image ()
  "Paste Image to Claude saves the clipboard image and pastes its path."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (clodhopper-test-with-clod
     (let ((clodhopper-claude-program "/bin/cat")
           pasted)
       (cl-letf (((symbol-function 'clodhopper--save-clipboard-image)
                  (lambda (file) (with-temp-file file (insert "PNG")) t))
                 ((symbol-function 'clodhopper--paste)
                  (lambda (_buffer text &rest _) (setq pasted text))))
         (clodhopper-paste-image))
       (should (string-match-p "/bench/images/clipboard-.*\\.png $" pasted))
       (should (file-exists-p (string-trim pasted)))
       ;; nothing on the clipboard: a clear message
       (cl-letf (((symbol-function 'clodhopper--save-clipboard-image) #'ignore))
         (should-error (clodhopper-paste-image) :type 'user-error))))))

;;;; Environment test fixes: names, modes, waiting, read

(defun clodhopper-test-fake-claude ()
  "A stand-in for claude that ignores its options (cat would exit on them)."
  (let ((file (make-temp-file "fake-claude")))
    (with-temp-file file (insert "#!/bin/sh\nexec cat\n"))
    (set-file-modes file #o755)
    file))

(ert-deftest clodhopper-test-claude-command ()
  "Sessions get the tab's name and a permission mode on the command line."
  ;; Clodhopper's own default (the sandbox turns it off)
  (should (equal (eval (car (get 'clodhopper-claude-permission-mode 'standard-value)) t)
                 "auto"))
  (let ((clodhopper-claude-program "claude"))
    (should (equal (clodhopper--claude-command) "claude"))
    (should (equal (clodhopper--claude-command "Claude: web" "auto")
                   (concat "claude --name " (shell-quote-argument "Claude: web")
                           " --permission-mode auto")))
    (should-error (clodhopper--claude-command nil "yolo; rm -rf ~"))))

(ert-deftest clodhopper-test-default-permission-mode ()
  "clodhopper-claude-permission-mode applies to every session started."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program (clodhopper-test-fake-claude))
          (clodhopper-claude-permission-mode "auto"))
      (clodhopper-claude-code)
      (should (string-match-p "--permission-mode auto\\'"
                              (car (last (process-command (get-buffer-process (current-buffer)))))))
      (should (equal clodhopper--permission-mode "auto")))))

(ert-deftest clodhopper-test-api-claude-mode-and-delivery ()
  "clod claude names the session, inherits the caller's mode, and says
when its prompt has been delivered."
  (clodhopper-test-with-api
   (let ((clodhopper-claude-program (clodhopper-test-fake-claude))
         (clodhopper--claude-start-checks 50)
         started)
     (clodhopper-claude-code)
     (let ((caller (current-buffer)))
       (with-current-buffer caller (setq clodhopper--permission-mode "auto"))
       (cl-letf (((symbol-function 'clodhopper--ready-p) #'always))
         (let ((reply (clodhopper-test-api "claude" :name "clod-test-helper" :text "hi"
                                           :caller (buffer-local-value 'clodhopper--id caller))))
           (setq started (get-buffer (alist-get 'name reply)))))
       (should (string-match-p "--name clod-test-helper --permission-mode auto"
                               (car (last (process-command (get-buffer-process started))))))
       (let ((status (clodhopper-test-api "status" :name "clod-test-helper")))
         (should (equal (alist-get 'pending status) nil))       ; delivered
         (should (equal (alist-get 'permission_mode status) "auto"))
         (should (equal (alist-get 'turns status) 0)))
       ;; turns count finished replies, for --wait
       (clodhopper-session-event (buffer-local-value 'clodhopper--id started) "Stop")
       (should (equal (alist-get 'turns (clodhopper-test-api "status" :name "clod-test-helper")) 1))
       ;; an unknown mode is refused
       (should-not (alist-get 'ok (clodhopper-test-api "claude" :name "clod-test-x" :mode "yolo")))))))

(ert-deftest clodhopper-test-api-read-trims-blank-lines ()
  (clodhopper-test-with-api
   (with-current-buffer (get-buffer-create "clod-test-screen")
     (insert "❯ hello\n\n\n   \n\n"))
   (should (equal (alist-get 'text (clodhopper-test-api "read" :name "clod-test-screen"))
                  "❯ hello\n"))))

;;;; The theme

(ert-deftest clodhopper-test-theme ()
  "The Terminal colours: black on pale yellow, readable terminal colours."
  (should (custom-theme-enabled-p 'clodhopper-terminal))
  (should-not (custom-theme-enabled-p 'mousemacs-default))
  (let ((attr (lambda (face key)
                ;; the theme's spec for FACE: ((t (:key value ...)))
                (plist-get (cadr (car (cadr (assq 'clodhopper-terminal
                                                  (get face 'theme-face)))))
                           key))))
    (should (equal (funcall attr 'default :background) "#fef49c"))
    (should (equal (funcall attr 'region :background) "#bfb875"))
    ;; yellow text is a darker yellow, so it shows on the background
    (should (equal (funcall attr 'term-color-yellow :foreground) "#999900"))))

;;;; The Clod Board, schedules and the todo list

(defmacro clodhopper-test-with-session (var &rest body)
  "Run BODY with VAR a Claude Code session (cat standing in) and a
throwaway sessions file and activity list."
  (declare (indent 1))
  `(clodhopper-test-with-panel clodhopper-claude-buffer
     (let ((clodhopper-claude-program clodhopper-test-claude)
           (clodhopper-sessions-file (make-temp-file "clod-sessions" nil ".eld"))
           (clodhopper-activity nil))
       (clodhopper-claude-code)
       (let ((,var (current-buffer)))
         (unwind-protect (progn ,@body)
           (delete-file clodhopper-sessions-file))))))

(ert-deftest clodhopper-test-session-details ()
  "Hooks fill in what the Board shows: cost, activity, tasks, subagents."
  (clodhopper-test-with-session session
    (let ((id (buffer-local-value 'clodhopper--id session)))
      (clodhopper-session-event id "StatusLine" nil nil
                                '((model . "Opus") (cost . 0.42) (context . 17)))
      (clodhopper-session-event id "PostToolUse" nil "auto"
                                '((tool . "Edit") (file . "/tmp/auth.py")))
      (clodhopper-session-event id "PostToolUse" nil nil
                                '((tool . "TodoWrite")
                                  (todos ((subject . "fix login") (status . "completed"))
                                         ((subject . "add tests") (status . "in_progress")))))
      (clodhopper-session-event id "TaskCreated" nil nil '((task_id . "t1") (subject . "update docs")))
      (clodhopper-session-event id "SubagentStart" nil nil '((agent_id . "a1") (agent_type . "Explore")))
      ;; Claude Code's prompt-suggestion helper: a stop, no type, no start
      (clodhopper-session-event id "SubagentStop" nil nil '((agent_id . "h1") (agent_type . "")))
      ;; a real one whose start was missed still shows
      (clodhopper-session-event id "SubagentStop" nil nil '((agent_id . "a2") (agent_type . "Plan")))
      (clodhopper-session-event id "Stop" nil nil
                                '((crons ((schedule . "0 9 * * 1-5") (prompt . "check the build")))))
      (with-current-buffer session
        (should (equal (plist-get clodhopper--info :cost) 0.42))
        (should (equal clodhopper--permission-mode "auto"))
        (should (equal (mapcar (lambda (todo) (plist-get todo :subject)) clodhopper--todos)
                       '("fix login" "add tests" "update docs")))
        (should (equal (plist-get (cdr (assoc "a1" clodhopper--subagents)) :type) "Explore"))
        (should-not (assoc "h1" clodhopper--subagents))
        (should (equal (plist-get (cdr (assoc "a2" clodhopper--subagents)) :type) "Plan"))
        (should (equal (cdr (assq 'prompt (car clodhopper--crons))) "check the build")))
      (should (equal (plist-get (car clodhopper-activity) :file) "/tmp/auth.py"))
      ;; the status line arriving after "finished" doesn't clear the marker
      (select-window (frame-first-window))
      (with-current-buffer session (setq clodhopper--attention 'done))
      (clodhopper-session-event id "StatusLine" nil nil '((cost . 0.5)))
      (should (eq (buffer-local-value 'clodhopper--attention session) 'done)))))

(ert-deftest clodhopper-test-board ()
  "The Board shows sessions, activity, schedule, todos and setup."
  (clodhopper-test-with-clod
   (clodhopper-test-with-session session
     (let ((id (buffer-local-value 'clodhopper--id session)))
       (with-temp-file (expand-file-name "TODO.md" (clodhopper-workspace-dir))
         (insert "# Todo\n- [ ] @web: add rate limiting\n- [x] done thing\n"))
       (clodhopper-schedule-add "Claude: morning" "09:00" "weekdays" "triage issues")
       (clodhopper-session-event id "StatusLine" nil nil '((cost . 1.25) (context . 30)))
       (clodhopper-session-event id "PostToolUse" nil nil '((tool . "Edit") (file . "/tmp/auth.py")))
       (let ((clodhopper-background-sessions nil)) (clodhopper-board-show))
       (unwind-protect
           (let ((text (with-current-buffer clodhopper-board-buffer (buffer-string))))
             (should (get-buffer-window clodhopper-board-buffer))
             (should (eq (window-parameter (get-buffer-window clodhopper-board-buffer) 'window-side)
                         'right))
             (dolist (expected (list (buffer-name session) "$1.25" "ctx 30%" "edited auth.py"
                                     "Weekdays 09:00" "Claude: morning"
                                     "@web: add rate limiting" "Skills" "MCP servers"))
               (ert-info (expected :prefix "shows: ")
                 (should (string-match-p (regexp-quote expected) text))))
             ;; the Board's [Add…] buttons ask their questions and add
             (cl-letf (((symbol-function 'read-string)
                        (lambda (prompt &rest _)
                          (cond ((string-prefix-p "Session" prompt) "Claude: evening")
                                ((string-prefix-p "Time" prompt) "18:30")
                                ((string-prefix-p "New todo" prompt) "board todo")
                                (t "from the board"))))
                       ((symbol-function 'completing-read) (lambda (&rest _) "daily")))
               (with-current-buffer clodhopper-board-buffer
                 (goto-char (point-min))
                 (let (adds)
                   (while (search-forward "[Add…]" nil t)
                     (push (button-at (match-beginning 0)) adds))
                   (should (= (length adds) 2))
                   (dolist (b adds) (with-current-buffer clodhopper-board-buffer
                                      (button-activate b))))))
             (should (assoc '(name . "Claude: evening")
                            (mapcar (lambda (i) (list (assq 'name i))) (clodhopper-schedules))))
             (should (seq-find (lambda (todo) (equal (plist-get todo :text) "board todo"))
                               (clodhopper-todos)))
             ;; ticking a todo on the Board updates TODO.md
             (clodhopper-todo-toggle 2)
             (should (plist-get (car (clodhopper-todos)) :done)))
         (clodhopper-board-hide)
         (let ((b (get-file-buffer (clodhopper-todo-file)))) (when b (kill-buffer b))))))))

(ert-deftest clodhopper-test-board-background ()
  "The Board lists Claude Code's background sessions, from
`claude agents --json', with Attach, Logs and Stop."
  (let* ((json "[{\"pid\":1,\"cwd\":\"/tmp\",\"kind\":\"interactive\",\"sessionId\":\"aaa\",\"name\":\"in a tab\",\"status\":\"idle\"},
                 {\"pid\":2,\"cwd\":\"/tmp\",\"kind\":\"background\",\"id\":\"bg1\",\"sessionId\":\"bbb\",\"name\":\"nightly docs\",\"status\":\"busy\",\"startedAt\":1797077482983}]")
         (sessions (clodhopper-background--parse json)))
    ;; interactive sessions are left out; the short id is preferred
    (should (equal (mapcar #'clodhopper-background-name sessions) '("nightly docs")))
    (should (equal (clodhopper-background-id (car sessions)) "bg1"))
    (should (equal (clodhopper-background-id '((sessionId . "bbb"))) "bbb"))
    (should-not (clodhopper-background--parse "not json"))
    (clodhopper-test-with-clod
     (clodhopper-test-with-panel "nightly docs"
       ;; Claude Code stands in as a script that ignores its arguments
       ;; and stays running, as `claude attach' does
       (let* ((clodhopper-background-sessions sessions)
              (clodhopper-claude-program
               (let ((script (expand-file-name "claude" clodhopper-clod-dir)))
                 (with-temp-file script (insert "#!/bin/sh\nexec cat\n"))
                 (set-file-modes script #o755)
                 script))
              ran)
         (cl-letf (((symbol-function 'clodhopper-background-fetch) #'ignore)
                   ((symbol-function 'clodhopper-background--run)
                    (lambda (args) (push args ran) "some output\n"))
                   ((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
           (clodhopper-board-show)
           (unwind-protect
               (let ((button (lambda (label)
                               (with-current-buffer clodhopper-board-buffer
                                 (goto-char (point-min))
                                 (search-forward label)
                                 (button-activate (button-at (match-beginning 0)))))))
                 (let ((text (with-current-buffer clodhopper-board-buffer (buffer-string))))
                   (dolist (expected '("Background" "nightly docs  busy" "[Attach]" "[Logs]"
                                       "[Agent View]"))
                     (ert-info (expected :prefix "shows: ")
                       (should (string-match-p (regexp-quote expected) text))))
                   (should-not (string-match-p "in a tab" text)))
                 (funcall button "[Stop]")
                 (should (equal (car ran) '("stop" "bg1")))
                 ;; Attach opens a dock tab running `claude attach', and the
                 ;; session leaves the Background list while it's attached.
                 ;; (The Board is hidden first: in batch mode, starting vterm
                 ;; beside a side window crashes Emacs's line-number code.)
                 (clodhopper-board-hide)
                 (funcall button "[Attach]")
                 ;; Logs runs `claude logs ID' in a terminal tab, replacing
                 ;; the last one for that session
                 (let (sent)
                   (cl-letf (((symbol-function 'clodhopper--when-ready)
                              (lambda (_buffer action &rest _)
                                (cl-letf (((symbol-function 'vterm-send-string)
                                           (lambda (text &rest _) (push text sent)))
                                          ((symbol-function 'vterm-send-return) #'ignore))
                                  (funcall action)))))
                     (let ((first (clodhopper-background-logs (car sessions)))
                           (second (clodhopper-background-logs (car sessions))))
                       (should-not (buffer-live-p first))
                       (should (equal (buffer-name second) "Logs: nightly docs"))
                       (should (eq (buffer-local-value 'mousemacs-buffer-area second) 'dock))
                       (should (string-suffix-p " logs bg1" (car sent))))))
                 (let ((tab (get-buffer "nightly docs")))
                   (should tab)
                   (should (equal (buffer-local-value 'clodhopper--background-id tab) "bg1"))
                   (should (eq (buffer-local-value 'mousemacs-buffer-area tab) 'dock))
                   (should-not clodhopper-background-sessions)
                   (should-not (clodhopper-background--parse json))))
             (clodhopper-board-hide)
             (let ((logs (get-buffer "Logs: nightly docs"))
                   (kill-buffer-query-functions nil))
               (when logs (kill-buffer logs))))))))))

(ert-deftest clodhopper-test-background-markers ()
  "A background session that stops working gets ●: on the Board, or on
its tab if it is attached."
  (let ((clodhopper-background--states nil)
        (clodhopper-background--started nil)
        (clodhopper-background-attention nil)
        (clodhopper-background--attention-drawn nil)
        (clodhopper-background-sessions nil)
        (changes 0)
        (clodhopper-background-change-hook nil)
        (entry (lambda (id state) `((kind . "background") (id . ,id) (name . ,(concat "job " id))
                                    (status . ,(if (equal state "working") "busy" "idle"))
                                    (state . ,state)))))
    (add-hook 'clodhopper-background-change-hook (lambda () (cl-incf changes)))
    (should (eq (clodhopper-background-state '((status . "busy"))) 'working))
    (should (eq (clodhopper-background-state '((status . "idle"))) 'done))
    (should (eq (clodhopper-background-state '((state . "needs_input"))) 'waiting))
    ;; already done when first seen: no marker
    (clodhopper-background--update (list (funcall entry "a" "done")))
    (should-not clodhopper-background-attention)
    ;; working, then done: marked
    (clodhopper-background--update (list (funcall entry "a" "done") (funcall entry "b" "working")))
    (should-not clodhopper-background-attention)
    (clodhopper-background--update (list (funcall entry "a" "done") (funcall entry "b" "done")))
    (should (equal clodhopper-background-attention '(("b" . done))))
    (let ((before changes))
      ;; asking from the start: marked; nothing new: no redraw
      (clodhopper-background--update (list (funcall entry "b" "done") (funcall entry "c" "waiting")))
      (should (equal (alist-get "c" clodhopper-background-attention nil nil #'equal) 'waiting))
      (should (> changes before))
      (setq before changes)
      (clodhopper-background--update (list (funcall entry "b" "done") (funcall entry "c" "waiting")))
      (should (= changes before)))
    ;; the Board shows the marks
    (let ((clodhopper-background-fetch-orig nil))
      (cl-letf (((symbol-function 'clodhopper-background-fetch) #'ignore))
        (with-temp-buffer
          (clodhopper-board--background)
          (should (string-match-p "● job b" (buffer-string)))
          (should (string-match-p "● job c  NEEDS YOU" (buffer-string)))
          (should (string-match-p "\\[New Background…\\]" (buffer-string))))))
    ;; dealing with one clears it; working again clears it too
    (clodhopper-background-seen (funcall entry "c" "waiting"))
    (should-not (assoc "c" clodhopper-background-attention))
    (clodhopper-background--update (list (funcall entry "b" "working")))
    (should-not clodhopper-background-attention)
    ;; attached: the tab gets the marker, not the Board
    (let ((tab (generate-new-buffer "job b")))
      (unwind-protect
          (progn
            (with-current-buffer tab (setq clodhopper--background-id "b"))
            (clodhopper-background--update (list (funcall entry "b" "done")))
            (should (eq (buffer-local-value 'clodhopper--attention tab) 'done))
            (should-not clodhopper-background-attention)
            (should-not clodhopper-background-sessions))
        (kill-buffer tab)))))

(ert-deftest clodhopper-test-refused-permission-unsticks-tab ()
  "No hook fires when the user refuses a permission: a tab whose hooks
last said working, but whose session agent view lists as idle, is
marked as needing the user, once its hooks have been quiet a while."
  (clodhopper-test-with-session session
    (let* ((id (buffer-local-value 'clodhopper--id session))
           (entries (lambda (status)
                      `(((kind . "interactive") (sessionId . "s-1") (status . ,status))
                        ((kind . "interactive") (sessionId . "other") (status . "idle")))))
           (changes 0)
           (clodhopper-session-change-hook (list (lambda () (cl-incf changes)))))
      (clodhopper-session-event id "SessionStart" "s-1")
      (clodhopper-session-event id "UserPromptSubmit" "s-1")
      (let ((sent (buffer-local-value 'clodhopper--last-event session))
            (turns (buffer-local-value 'clodhopper--turns session)))
        ;; a listing from just after the prompt may lag: ignored
        (clodhopper-background--correct-tabs (funcall entries "idle") (+ sent 1))
        (should (eq (buffer-local-value 'clodhopper--state session) 'working))
        ;; busy: still working
        (clodhopper-background--correct-tabs (funcall entries "busy") (+ sent 60))
        (should (eq (buffer-local-value 'clodhopper--state session) 'working))
        ;; idle, hooks quiet: it needs the user
        (let ((before changes))
          (cl-letf (((symbol-function 'clodhopper--looking-at-p) #'ignore))
            (clodhopper-background--correct-tabs (funcall entries "idle") (+ sent 60)))
          (should (> changes before)))
        (should (eq (buffer-local-value 'clodhopper--state session) 'waiting))
        (should (eq (buffer-local-value 'clodhopper--attention session) 'waiting))
        (should (= (buffer-local-value 'clodhopper--turns session) (1+ turns)))
        ;; only once
        (clodhopper-background--correct-tabs (funcall entries "idle") (+ sent 90))
        (should (= (buffer-local-value 'clodhopper--turns session) (1+ turns)))
        ;; done sessions are left alone
        (clodhopper-session-event id "Stop" "s-1")
        (clodhopper-background--correct-tabs (funcall entries "idle") (+ (float-time) 60))
        (should (eq (buffer-local-value 'clodhopper--state session) 'done))))))

(ert-deftest clodhopper-test-new-background-session ()
  "New Background starts `claude --bg' with the prompt, name and mode,
and watches the session from the start."
  (clodhopper-test-with-clod
   (let* ((args-file (expand-file-name "args" clodhopper-clod-dir))
          (clodhopper-claude-program
           (let ((script (expand-file-name "claude" clodhopper-clod-dir)))
             (with-temp-file script
               (insert "#!/bin/sh\n"
                       "if [ \"$1\" = --bg ]; then printf '%s\\n' \"$@\" > " (shell-quote-argument args-file)
                       "; echo 'backgrounded · bg9 · nightly'; else echo '[]'; fi\n"))
             (set-file-modes script #o755)
             script))
          (clodhopper-claude-permission-mode "auto")
          (clodhopper-background--states nil)
          (clodhopper-background--started nil)
          (clodhopper-background-attention nil)
          (clodhopper-background--process nil)
          (messages nil))
     (cl-letf (((symbol-function 'message)
                (lambda (fmt &rest args) (when fmt (push (apply #'format fmt args) messages)))))
       (clodhopper-new-background-session "write the docs" "nightly" (clodhopper-workspace-dir))
       (with-timeout (10 (error "claude --bg didn't finish"))
         (while (not (seq-find (lambda (m) (string-prefix-p "Started" m)) messages))
           (accept-process-output nil 0.1))))
     (should (equal (with-temp-buffer (insert-file-contents args-file)
                                      (split-string (buffer-string) "\n" t))
                    '("--bg" "--name" "nightly" "--permission-mode" "auto" "write the docs")))
     (should (equal clodhopper-background--started '("bg9")))
     ;; not listed yet: still watched; listed as done: marked
     (clodhopper-background--update nil)
     (should (equal clodhopper-background--started '("bg9")))
     (clodhopper-background--update '(((kind . "background") (id . "bg9") (state . "done"))))
     (should-not clodhopper-background--started)
     (should (equal clodhopper-background-attention '(("bg9" . done))))
     (should-error (clodhopper-new-background-session "  " "" (clodhopper-workspace-dir))
                   :type 'user-error))))

(ert-deftest clodhopper-test-schedule ()
  "Scheduled prompts run on their days, at their time, once."
  (should (clodhopper--schedule-day-p "daily"))
  (let ((monday (encode-time 0 0 12 7 12 2026))     ; Mon 7 Dec 2026
        (saturday (encode-time 0 0 12 12 12 2026)))
    (should (clodhopper--schedule-day-p "weekdays" monday))
    (should-not (clodhopper--schedule-day-p "weekdays" saturday))
    (should (clodhopper--schedule-day-p "weekends" saturday))
    (should (clodhopper--schedule-day-p "mon,wed" monday))
    (should-not (clodhopper--schedule-day-p "tue, thu" monday)))
  (clodhopper-test-with-clod
   (let ((now (format-time-string "%H:%M"))
         (clodhopper--schedule-ran nil)
         ran)
     (clodhopper--write-schedules
      `(((name . "Claude: now") (at . ,now) (days . "daily") (prompt . "hello"))
        ((name . "Claude: off") (at . ,now) (days . "daily") (prompt . "x") (enabled . :json-false))
        ((name . "Claude: later") (at . "25:00") (days . "daily") (prompt . "x"))))
     (cl-letf (((symbol-function 'clodhopper-schedule-run)
                (lambda (item) (push (cdr (assq 'name item)) ran))))
       (clodhopper--schedule-tick)
       (clodhopper--schedule-tick))           ; not twice in the same minute
     (should (equal ran '("Claude: now"))))))

(ert-deftest clodhopper-test-clod-hook-end-to-end ()
  "clod hook sends Emacs a small summary of a hook, never file contents."
  (unless (bound-and-true-p server-process) (server-start))
  (clodhopper-test-with-session session
    (let* ((process-environment
            (append (list (concat "EMACS_SOCKET_NAME=" (expand-file-name server-name server-socket-dir))
                          (concat "CLODHOPPER_SESSION=" (buffer-local-value 'clodhopper--id session)))
                    process-environment))
           (json (json-encode `((session_id . "s-1") (tool_name . "Write")
                                (tool_input (file_path . "/tmp/big.txt")
                                            (content . ,(make-string 50000 ?x))))))
           (proc (make-process :name "clod-hook" :buffer nil :connection-type 'pipe
                               :sentinel #'ignore
                               :command (list (expand-file-name "clod" clodhopper-bin-dir)
                                              "hook" "PostToolUse"))))
      (process-send-string proc json)
      (process-send-eof proc)
      (let ((deadline (+ (float-time) 15)))
        (while (and (process-live-p proc) (< (float-time) deadline))
          (accept-process-output proc 0.1)))
      (let ((item (car clodhopper-activity)))
        (should (equal (plist-get item :file) "/tmp/big.txt"))
        (should (equal (plist-get item :tool) "Write"))
        (should-not (string-match-p "xxxx" (format "%S" item)))))))

;;;; Claude Code's editor connection

(defmacro clodhopper-test-with-ide (&rest body)
  "Run BODY with the editor connection's server running, its lock file
in a temporary folder."
  `(let ((clodhopper-ide t)
         (clodhopper-ide-lock-dir (file-name-as-directory (make-temp-file "clod-ide" t))))
     (clodhopper-ide-start)
     (unwind-protect (progn ,@body)
       (clodhopper-ide-stop)
       (delete-directory clodhopper-ide-lock-dir t))))

(defun clodhopper-test-ide-connect (&optional headers)
  "Connect to the server as Claude Code would; return (WS . RECEIVED),
RECEIVED a list (newest first) of the messages it got, in a cons cell."
  (let* ((received (list nil))
         (ws (websocket-open (format "ws://127.0.0.1:%d" clodhopper-ide--port)
                             :protocols '("mcp")
                             :custom-header-alist headers
                             :on-message (lambda (_ws frame)
                                           (push (let ((json-object-type 'alist)
                                                       (json-array-type 'list) (json-false nil))
                                                   (json-read-from-string (websocket-frame-text frame)))
                                                 (car received)))
                             :on-error #'ignore)))
    (let ((deadline (+ (float-time) 3)))
      (while (and (eq (websocket-ready-state ws) 'connecting) (< (float-time) deadline))
        (accept-process-output nil 0.05)))
    (cons ws received)))

(defun clodhopper-test-ide-wait (conn id)
  "Wait for the reply to request ID on CONN; return it."
  (let ((deadline (+ (float-time) 3)) reply)
    (while (and (not (setq reply (seq-find (lambda (m) (equal (alist-get 'id m) id))
                                           (cadr conn))))
                (< (float-time) deadline))
      (accept-process-output nil 0.05))
    reply))

(defun clodhopper-test-ide-call (conn id method &optional params)
  "Send request ID METHOD with PARAMS on CONN; return the reply."
  (websocket-send-text (car conn)
                       (json-encode `((jsonrpc . "2.0") (id . ,id) (method . ,method)
                                      ,@(when params `((params . ,params))))))
  (clodhopper-test-ide-wait conn id))

(defun clodhopper-test-ide-texts (reply)
  (mapcar (lambda (c) (alist-get 'text c)) (alist-get 'content (alist-get 'result reply))))

(ert-deftest clodhopper-test-ide-lock-and-auth ()
  "A lock file with a secret token; connections without it are refused."
  (clodhopper-test-with-ide
   (let* ((lock (clodhopper-ide--lock-file))
          (data (let ((json-object-type 'alist)) (json-read-file lock))))
     (should (equal (alist-get 'transport data) "ws"))
     (should (equal (alist-get 'authToken data) clodhopper-ide--token))
     (should (= (file-modes lock) #o600))
     (should (member (format "CLAUDE_CODE_SSE_PORT=%d" clodhopper-ide--port)
                     (clodhopper--terminal-environment)))
     ;; (judged by whether the server accepted it as a client)
     ;; no token: refused
     (let ((bad (clodhopper-test-ide-connect)))
       (accept-process-output nil 0.3)
       (should (null clodhopper-ide--clients))
       (ignore-errors (websocket-close (car bad))))
     ;; a web page (Origin): refused, even with the token
     (let ((web (clodhopper-test-ide-connect
                 `(("x-claude-code-ide-authorization" . ,clodhopper-ide--token)
                   ("Origin" . "https://evil.example")))))
       (accept-process-output nil 0.3)
       (should (null clodhopper-ide--clients))
       (ignore-errors (websocket-close (car web))))
     ;; with the token: accepted
     (let ((good (clodhopper-test-ide-connect
                  `(("x-claude-code-ide-authorization" . ,clodhopper-ide--token)))))
       (accept-process-output nil 0.3)
       (should (= (length clodhopper-ide--clients) 1))
       (websocket-close (car good))))))

(ert-deftest clodhopper-test-ide-tools-and-selection ()
  "Claude Code's handshake, the tools, and the selection as you move."
  (clodhopper-test-with-ide
   (let* ((conn (clodhopper-test-ide-connect
                 `(("x-claude-code-ide-authorization" . ,clodhopper-ide--token))))
          (file (make-temp-file "clod-ide" nil ".txt" "one\ntwo\nthree\n"))
          (buffer (find-file-noselect file)))
     (unwind-protect
         (save-window-excursion
           (let ((init (clodhopper-test-ide-call conn 1 "initialize")))
             (should (alist-get 'serverInfo (alist-get 'result init)))
             ;; false is false, not the string "json-false" (Claude Code
             ;; hung up on that)
             (should-not (string-match-p "json-false" (format "%S" init))))
           (let ((names (mapcar (lambda (tool) (alist-get 'name tool))
                                (alist-get 'tools (alist-get 'result (clodhopper-test-ide-call conn 2 "tools/list"))))))
             ;; only the selection and diffs: each tool costs context
             (should (equal (sort names #'string<)
                            '("closeAllDiffTabs" "close_tab" "getCurrentSelection"
                              "getLatestSelection" "openDiff"))))
           ;; the user selects "two" (line 1, 0-based)
           (delete-other-windows)
           (switch-to-buffer buffer)
           (transient-mark-mode 1)
           (goto-char (point-min)) (forward-line 1)
           (set-mark (point)) (end-of-line) (activate-mark)
           (clodhopper-ide--send-selection)
           (let ((deadline (+ (float-time) 3)) note)
             (while (and (not (setq note (seq-find (lambda (m) (equal (alist-get 'method m) "selection_changed"))
                                                   (cadr conn))))
                         (< (float-time) deadline))
               (accept-process-output nil 0.05))
             (should note)
             (let ((params (alist-get 'params note)))
               (should (equal (alist-get 'text params) "two"))
               (should (equal (alist-get 'line (alist-get 'start (alist-get 'selection params))) 1))
               (should (equal (alist-get 'character (alist-get 'end (alist-get 'selection params))) 3))))
           ;; and on request
           (let ((sel (json-read-from-string
                       (car (clodhopper-test-ide-texts
                             (clodhopper-test-ide-call conn 3 "tools/call" '((name . "getCurrentSelection"))))))))
             (should (equal (alist-get 'text sel) "two")))
           ;; no other tools: Claude can't save or open files through it
           (should (alist-get 'error (clodhopper-test-ide-call conn 4 "tools/call"
                                                               `((name . "saveDocument")
                                                                 (arguments (filePath . ,file)))))))
       (websocket-close (car conn))
       (kill-buffer buffer)
       (delete-file file)))))

(ert-deftest clodhopper-test-ide-diff ()
  "Proposed changes appear as a diff tab; Accept and Reject answer Claude."
  (clodhopper-test-with-ide
   (let* ((conn (clodhopper-test-ide-connect
                 `(("x-claude-code-ide-authorization" . ,clodhopper-ide--token))))
          (file (make-temp-file "clod-ide" nil ".txt" "one\ntwo\n")))
     (unwind-protect
         (save-window-excursion
           (delete-other-windows)
           (let ((args `((old_file_path . ,file) (new_file_path . ,file)
                         (new_file_contents . "one\nTWO\n") (tab_name . "edit-1"))))
             (websocket-send-text (car conn)
                                  (json-encode `((jsonrpc . "2.0") (id . 7) (method . "tools/call")
                                                 (params (name . "openDiff") (arguments . ,args)))))
             (let ((deadline (+ (float-time) 3)))
               (while (and (null clodhopper-ide--pending) (< (float-time) deadline))
                 (accept-process-output nil 0.05)))
             (let ((tab (caar clodhopper-ide--pending)))
               (should (buffer-live-p tab))
               (should (string-match-p "^\\+TWO" (with-current-buffer tab (buffer-string))))
               (should (get-buffer-window tab))
               (with-current-buffer tab (clodhopper-ide-accept)))
             (should (equal (clodhopper-test-ide-texts (clodhopper-test-ide-wait conn 7))
                            '("FILE_SAVED" "one\nTWO\n")))
             ;; the file itself is left to Claude Code to write
             (should (equal (with-temp-buffer (insert-file-contents file) (buffer-string)) "one\ntwo\n"))
             ;; closing a proposal's tab rejects it
             (websocket-send-text (car conn)
                                  (json-encode `((jsonrpc . "2.0") (id . 8) (method . "tools/call")
                                                 (params (name . "openDiff")
                                                         (arguments . ,(cons '(tab_name . "edit-2") args))))))
             (let ((deadline (+ (float-time) 3)))
               (while (and (null clodhopper-ide--pending) (< (float-time) deadline))
                 (accept-process-output nil 0.05)))
             (kill-buffer (caar clodhopper-ide--pending))
             (should (equal (car (clodhopper-test-ide-texts (clodhopper-test-ide-wait conn 8)))
                            "DIFF_REJECTED"))))
       (websocket-close (car conn))
       (delete-file file)))))

;;;; Setting up a new machine

(ert-deftest clodhopper-test-setup ()
  "clodhopper-setup, on an empty home folder: a fresh workspace, the
bench and the skill link; run again, it changes nothing."
  (let* ((home (make-temp-file "clodhopper-home" t))
         (default-directory temporary-file-directory) ; not ~/..., with HOME changed
         (process-environment (cons (concat "HOME=" home) process-environment))
         (setup (expand-file-name "clodhopper-setup" clodhopper-bin-dir))
         (run (lambda ()
                (with-temp-buffer
                  (list (call-process setup nil t nil "--no-clone")
                        (buffer-string))))))
    (unwind-protect
        (progn
          (funcall run)
          (should (file-exists-p (expand-file-name "Clod/workspace/CLAUDE.md" home)))
          (should (file-exists-p (expand-file-name "Clod/workspace/.claude/settings.json" home)))
          (should (file-directory-p (expand-file-name "Clod/bench" home)))
          (let ((link (expand-file-name ".claude/skills/clodhopper" home)))
            (should (file-symlink-p link))
            (should (file-exists-p (expand-file-name "SKILL.md" link))))
          (should-not (string-match-p "done" (cadr (funcall run)))))
      (delete-directory home t))))

;;;; Byte compilation

(ert-deftest clodhopper-test-byte-compile ()
  "All Clodhopper files byte-compile without errors or warnings."
  (let* ((warnings nil)
         (byte-compile-dest-file-function
          (lambda (_) (make-temp-file "clodhopper-test" nil ".elc")))
         (byte-compile-log-warning-function
          (lambda (string &rest _) (push string warnings))))
    (dolist (file (directory-files
                   (expand-file-name "clodhopper" user-emacs-directory) t "\\.el\\'"))
      (ert-info ((format "compiling %s" (file-name-nondirectory file)))
        (should (byte-compile-file file))))
    ;; and without warnings
    (ert-info ((mapconcat #'identity (reverse warnings) "\n") :prefix "warnings:\n")
      (should-not warnings))))

;;;; The welcome page

(ert-deftest clodhopper-test-welcome-section ()
  "The welcome page is Clodhopper's, with a Claude section: buttons,
sessions open and the todo list."
  (skip-unless (featurep 'mousemacs-welcome))
  (clodhopper-test-with-clod
   (let ((clodhopper-claude-program "/bin/cat"))
     (with-temp-file (clodhopper-todo-file)
       (insert "- [ ] one\n- [x] two\n- [ ] three\n"))
     (unwind-protect
         (save-window-excursion
           (should (equal mousemacs-welcome-title "Clodhopper"))
           (should (memq #'clodhopper-welcome-section mousemacs-welcome-sections))
           (mousemacs-welcome)
           (let ((text (buffer-string)))
             (dolist (label '("Clodhopper" "Claude" "Claude Code" "New Session"
                              "New Background..." "Clod Board" "No sessions open."
                              "Todo for Claude: 2 items to do." "Ask the Clod"))
               (should (string-match-p (regexp-quote label) text)))))
       (when (get-buffer "Welcome") (kill-buffer "Welcome")))
     (let ((clodhopper-claude-program "no-such-claude"))
       (with-temp-buffer
         (clodhopper-welcome-section)
         (should (string-match-p "isn't installed" (buffer-string))))))))

;;; clodhopper-test.el ends here
