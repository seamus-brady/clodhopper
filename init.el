;;; init.el --- Clodhopper: Mousemacs with Claude  -*- lexical-binding: t -*-

;; settings from Options > Save Options and Customize go in custom.el
(setq custom-file (expand-file-name "custom.el" user-emacs-directory))

;; Clodhopper's theme: black on pale yellow, like Seamus's macOS
;; Terminal (themes/).  Set before Mousemacs loads, as it loads the theme.
;; Choose another with Options > Customize Emacs > Custom Themes.
(add-to-list 'custom-theme-load-path (expand-file-name "themes" user-emacs-directory))
(defvar mousemacs-theme)
(setq mousemacs-theme 'clodhopper-terminal)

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
