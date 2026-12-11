;;; clodhopper-test.el --- ERT tests for Clodhopper  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Loaded by run-tests.el after the full config has been loaded.  No
;; test talks to the Claude API: requests are built with :dry-run.

;;; Code:

(require 'ert)
(require 'cl-lib)

(defmacro clodhopper-test-with-key (env authinfo &rest body)
  "Run BODY with ANTHROPIC_API_KEY set to ENV and ~/.authinfo holding AUTHINFO."
  (declare (indent 2))
  `(let* ((file (make-temp-file "clodhopper-authinfo"))
          (process-environment (copy-sequence process-environment))
          (auth-sources (list file)))
     (unwind-protect
         (progn
           (setenv "ANTHROPIC_API_KEY" ,env)
           (with-temp-file file (insert (or ,authinfo "")))
           (auth-source-forget-all-cached)
           (cl-letf (((symbol-function 'exec-path-from-shell-copy-env) #'ignore))
             ,@body))
       (delete-file file)
       (auth-source-forget-all-cached))))

(defmacro clodhopper-test-with-chat (&rest body)
  "Run BODY, then remove the chat buffer and any panels it made."
  `(save-window-excursion
     (unwind-protect (progn ,@body)
       (when (get-buffer clodhopper-chat-buffer)
         (with-current-buffer clodhopper-chat-buffer
           (set-buffer-modified-p nil))
         (kill-buffer clodhopper-chat-buffer)))))

;;;; Loading

(ert-deftest clodhopper-test-loads-on-mousemacs ()
  "Clodhopper loads on top of Mousemacs as a library."
  (dolist (feature '(mousemacs clodhopper clodhopper-ai clodhopper-terminal))
    (should (featurep feature)))
  ;; Clodhopper's own custom.el, not Mousemacs's
  (should (equal custom-file (expand-file-name "custom.el" user-emacs-directory)))
  ;; the Mousemacs base is all there
  (should global-tab-line-mode)
  (should (memq 'mousemacs-default custom-enabled-themes)))

(ert-deftest clodhopper-test-menus ()
  "The Clod menu is in the menu bar, and Ask the Clod is in the Edit menu."
  (should (keymapp (lookup-key global-map [menu-bar clod])))
  (let ((menus (mapcar (lambda (keys) (aref keys 1))
                       (seq-filter (lambda (keys) (eq (aref keys 0) 'menu-bar))
                                   (where-is-internal 'clodhopper-ask global-map)))))
    (should (memq 'clod menus))
    (should (memq 'edit menus))))

;;;; Claude backend

(ert-deftest clodhopper-test-backend ()
  (should (eq gptel-backend clodhopper-backend))
  (should (equal (gptel-backend-name gptel-backend) "Claude"))
  (should (equal (gptel-backend-host gptel-backend) "api.anthropic.com"))
  (should (eq gptel-model 'claude-opus-5-5)))

(ert-deftest clodhopper-test-request ()
  "A request goes to Opus 5.5, streamed, with no sampling parameters."
  (with-temp-buffer
    (let* ((fsm (gptel-request "hello" :dry-run t :stream t))
           (data (plist-get (gptel-fsm-info fsm) :data)))
      (should (equal (plist-get data :model) "claude-opus-5-5"))
      (should (eq (plist-get data :stream) t))
      ;; Opus 5.5 rejects temperature / top_p / top_k
      (should-not (plist-member data :temperature))
      (should-not (plist-member data :top_p))
      (should (>= (plist-get data :max_tokens) 16000)))))

(ert-deftest clodhopper-test-api-key-from-env ()
  (clodhopper-test-with-key "sk-ant-env" nil
    (should (equal (clodhopper-api-key) "sk-ant-env"))
    ;; and gptel sends it
    (let ((headers (funcall (gptel-backend-header clodhopper-backend) nil)))
      (should (equal (cdr (assoc "x-api-key" headers)) "sk-ant-env")))))

(ert-deftest clodhopper-test-api-key-from-authinfo ()
  (clodhopper-test-with-key nil
      "machine api.anthropic.com login apikey password sk-ant-authinfo\n"
    (should (equal (clodhopper-api-key) "sk-ant-authinfo"))))

(ert-deftest clodhopper-test-api-key-missing ()
  (clodhopper-test-with-key "" nil
    (should-error (clodhopper-api-key) :type 'user-error)))

;;;; Ask / Explain

(ert-deftest clodhopper-test-ask-quotes-selection ()
  (clodhopper-test-with-chat
   (with-temp-buffer
     (insert "(defun foo () 42)")
     (transient-mark-mode 1)
     (set-mark (point-min))
     (goto-char (point-max))
     (activate-mark)
     (clodhopper-ask))
   (with-current-buffer clodhopper-chat-buffer
     (should gptel-mode)
     (should (string-match-p "```\n(defun foo () 42)\n```"
                             (buffer-string))))
   (should (get-buffer-window clodhopper-chat-buffer))))

(ert-deftest clodhopper-test-explain-sends ()
  (clodhopper-test-with-chat
   (let (sent)
     (cl-letf (((symbol-function 'gptel-send)
                (lambda (&rest _) (setq sent (buffer-string)))))
       (with-temp-buffer
         (insert "x = 1")
         (transient-mark-mode 1)
         (set-mark (point-min))
         (goto-char (point-max))
         (activate-mark)
         (clodhopper-explain)))
     (should (string-match-p "Explain this:\n\n```\nx = 1\n```" sent)))))

(ert-deftest clodhopper-test-explain-needs-selection ()
  (with-temp-buffer
    (should-error (clodhopper-explain) :type 'user-error)))

;;;; Panels

(defmacro clodhopper-test-with-panel (buffer-name &rest body)
  "Run BODY in a one-window frame, then kill BUFFER-NAME."
  (declare (indent 1))
  `(save-window-excursion
     (delete-other-windows)
     (unwind-protect (progn ,@body)
       (let ((buffer (get-buffer ,buffer-name)))
         (when buffer
           (let ((kill-buffer-query-functions nil))
             (kill-buffer buffer)))))))

(ert-deftest clodhopper-test-terminal-toggle ()
  "The terminal panel opens below the file window and closes again."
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

(ert-deftest clodhopper-test-claude-code-panel ()
  "Claude Code runs in the project directory, in a panel on the right."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (default-directory temporary-file-directory)
          (file-window (selected-window)))
      (clodhopper-claude-code)
      (let ((window (get-buffer-window clodhopper-claude-buffer)))
        (should (eq (window-in-direction 'right file-window) window))
        (should (member "/bin/cat"
                        (process-command
                         (get-buffer-process clodhopper-claude-buffer))))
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

;; Every buffer has a tab, so panels can be managed with the tabs and
;; menus like anything else.
(ert-deftest clodhopper-test-panels-have-tabs ()
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (file-window (selected-window)))
      (clodhopper-claude-code)
      (let ((claude (current-buffer)))
        (should tab-line-mode)
        (should-not (string-prefix-p "*" (buffer-name claude)))
        ;; and it still has a tab from a file window
        (with-selected-window file-window
          (with-temp-buffer
            (should (memq claude (mousemacs-tabs)))))))))

(ert-deftest clodhopper-test-panel-can-switch-tabs ()
  "Choosing another tab in a panel shows it there, like any window."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (other (get-buffer-create "clodhopper-test-file")))
      (unwind-protect
          (progn
            (clodhopper-claude-code)
            (let ((panel (selected-window)))
              (should-not (window-dedicated-p panel))
              (switch-to-buffer other)
              (should (eq (window-buffer panel) other))
              (switch-to-buffer clodhopper-claude-buffer)
              (should (eq (window-buffer panel) (get-buffer clodhopper-claude-buffer)))))
        (kill-buffer other)))))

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
      (let ((process (get-buffer-process clodhopper-claude-buffer)))
        (while (process-live-p process) (accept-process-output process 0.1))
        (accept-process-output nil 0.3))
      (should-not (get-buffer clodhopper-claude-buffer))
      (should (= (length (window-list)) 1)))))

(ert-deftest clodhopper-test-panel-hide-when-only-window ()
  "Toggling a panel that fills the frame shows a file buffer instead."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (delete-other-windows)
      (clodhopper-claude-code)
      (should (= (length (window-list)) 1))
      (should-not (eq (window-buffer) (get-buffer clodhopper-claude-buffer))))))

(ert-deftest clodhopper-test-right-panels-stack ()
  "Opening the chat beside Claude Code stacks it under Claude Code."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat")
          (file-window (selected-window)))
      (unwind-protect
          (let ((width (progn (clodhopper-claude-code)
                              (window-total-width file-window))))
            (select-window file-window)
            (clodhopper-ask)
            (should (= (window-total-width file-window) width))
            ;; and they share the height
            (should (>= (window-total-height (get-buffer-window clodhopper-chat-buffer))
                        (/ (frame-height) 3)))
            (should (eq (window-in-direction
                         'below (get-buffer-window clodhopper-claude-buffer))
                        (get-buffer-window clodhopper-chat-buffer))))
        (when (get-buffer clodhopper-chat-buffer)
          (with-current-buffer clodhopper-chat-buffer (set-buffer-modified-p nil))
          (kill-buffer clodhopper-chat-buffer))))))

(ert-deftest clodhopper-test-quiet-native-comp ()
  (should (eq native-comp-async-report-warnings-errors 'silent)))

(ert-deftest clodhopper-test-terminal-gets-ctrl-keys ()
  "Ctrl keys in a terminal go to the program, not the Mousemacs shortcuts."
  (clodhopper-test-with-panel clodhopper-claude-buffer
    (let ((clodhopper-claude-program "/bin/cat"))
      (clodhopper-claude-code)
      (dolist (key '("C-a" "C-e" "C-r" "C-k" "C-w" "C-o" "C-f" "C-b" "C-d" "C-n"))
        (ert-info (key :prefix "key: ")
          (should (string-prefix-p "eat-" (symbol-name (key-binding (kbd key))))))))
    ;; but not in file buffers
    (with-temp-buffer
      (should (eq (key-binding (kbd "C-s")) 'save-buffer)))))

(ert-deftest clodhopper-test-chat-panel ()
  "The chat opens in a panel on the right."
  (clodhopper-test-with-panel clodhopper-chat-buffer
    (let ((file-window (selected-window)))
      (clodhopper-ask)
      (should (eq (window-in-direction 'right file-window)
                  (get-buffer-window clodhopper-chat-buffer)))
      (with-current-buffer clodhopper-chat-buffer
        (set-buffer-modified-p nil)))))

(ert-deftest clodhopper-test-claude-code-missing ()
  (let ((clodhopper-claude-program "no-such-claude-program"))
    (should-error (clodhopper-claude-code) :type 'user-error)))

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
