;;; init.el --- Clodhopper: Mousemacs with Claude  -*- lexical-binding: t -*-

;; settings from Options > Save Options and Customize go in custom.el
(setq custom-file (expand-file-name "custom.el" user-emacs-directory))

;; Mousemacs is the base layer (the mousemacs/ git submodule)
(add-to-list 'load-path (expand-file-name "mousemacs/mousemacs" user-emacs-directory))
(require 'mousemacs)

;; then the Clodhopper layers on top
(add-to-list 'load-path (expand-file-name "clodhopper" user-emacs-directory))
(require 'clodhopper)

;; only one frame - files opened from outside Emacs go to this one
(require 'server)
(unless (server-running-p)
  (server-start))
(setq ns-pop-up-frames nil)

;; load settings saved with Options > Save Options (or Customize) last,
;; so they override the defaults above
(load custom-file 'noerror)

;;; init.el ends here
