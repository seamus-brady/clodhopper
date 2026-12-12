;;; run-tests.el --- Load Clodhopper in a sandbox and run its ERT tests  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Usage:  emacs --batch -l test/run-tests.el      (or: make test)
;;
;; The config (init.el, clodhopper/ and the mousemacs/ submodule) is
;; copied into a sandbox Emacs home, .test-home/ in the repo or
;; $CLODHOPPER_TEST_HOME, so ~/.emacs.d is never touched.  Packages are
;; installed there on the first run and reused after.
;;
;; Set CLODHOPPER_TEST_SELECTOR to an ERT selector regexp to run a
;; subset of the tests.

;;; Code:

(require 'ert)
(require 'package)

(defconst clodhopper-test-repo
  (file-name-directory
   (directory-file-name
    (file-name-directory (or load-file-name buffer-file-name))))
  "The root of the Clodhopper repository.")

(defconst clodhopper-test-home
  (file-name-as-directory
   (expand-file-name (or (getenv "CLODHOPPER_TEST_HOME") ".test-home")
                     clodhopper-test-repo))
  "Sandbox Emacs home the config is loaded from.")

(unless (file-exists-p (expand-file-name "mousemacs/mousemacs/mousemacs.el"
                                         clodhopper-test-repo))
  (error "The mousemacs submodule is missing: run git submodule update --init"))

;; Refresh the sandbox copy of the config, keeping installed packages.
(make-directory clodhopper-test-home t)
(copy-file (expand-file-name "init.el" clodhopper-test-repo)
           (expand-file-name "init.el" clodhopper-test-home) t)
(dolist (dir '("clodhopper" "mousemacs" "bin" "skills" "templates" "themes"))
  (let ((dest (expand-file-name dir clodhopper-test-home)))
    (when (file-directory-p dest)
      (delete-directory dest t))
    (copy-directory (expand-file-name dir clodhopper-test-repo)
                    dest nil t t)))

;; Point Emacs at the sandbox and activate already-installed packages,
;; as normal (non-batch) startup does before reading init.el.
(setq user-emacs-directory clodhopper-test-home
      package-user-dir (expand-file-name "elpa" clodhopper-test-home)
      server-name (format "clodhopper-test-%d" (emacs-pid)))
(package-initialize)

;; never touch the real ~/Clod (not even Claude's tools, which init loads),
;; and never reopen saved Claude Code sessions.  No permission mode
;; either: tests stand cat in for claude, and cat takes no options.
(defvar clodhopper-reopen-sessions)
(setq clodhopper-reopen-sessions nil)
(defvar clodhopper-claude-permission-mode)
(setq clodhopper-claude-permission-mode nil)
;; the editor connection is started by its own test, with a lock-file
;; folder of its own, never in ~/.claude/ide
(defvar clodhopper-ide)
(setq clodhopper-ide nil)
(defvar clodhopper-clod-dir)
(setq clodhopper-clod-dir (expand-file-name "no-clod/" clodhopper-test-home))

(load (expand-file-name "init.el" clodhopper-test-home) nil t)

(load (expand-file-name "test/clodhopper-test.el" clodhopper-test-repo) nil t)

(ert-run-tests-batch-and-exit
 (let ((selector (getenv "CLODHOPPER_TEST_SELECTOR")))
   (if (and selector (not (string-empty-p selector))) selector t)))

;;; run-tests.el ends here
