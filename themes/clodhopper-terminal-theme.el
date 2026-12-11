;;; clodhopper-terminal-theme.el --- Seamus's Terminal colours  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; The colours of Seamus's macOS Terminal profile ("Seamus"): black text
;; on pale yellow, with a darker yellow selection.  Otherwise like
;; mousemacs-default.  Terminals (vterm) use macOS Terminal's standard
;; ANSI colours, which stay readable on yellow.

;;; Code:

(deftheme clodhopper-terminal
  "Black on pale yellow, like Seamus's macOS Terminal.")

(let ((paper "#fef49c")       ; Terminal's background
      (ink "#000000")         ; Terminal's text
      (selection "#bfb875")   ; Terminal's selection
      (line "#f4e98c")        ; the current line: a shade darker
      (field "#fffbe0"))      ; input fields: a shade lighter
  (custom-theme-set-faces
   'clodhopper-terminal

   `(default ((t (:background ,paper :foreground ,ink))))
   '(mouse ((t (:foreground "grey15"))))
   '(cursor ((t (:background "grey15"))))
   `(fringe ((t (:background ,paper))))

   '(font-lock-comment-face ((t (:italic t :foreground "ForestGreen"))))
   '(font-lock-string-face ((t (:foreground "DarkMagenta"))))
   '(font-lock-keyword-face ((t (:foreground "NavyBlue"))))
   '(font-lock-warning-face ((t (:bold t :foreground "VioletRed"))))
   '(font-lock-constant-face ((t (:foreground "Blue"))))
   '(font-lock-type-face ((t (:foreground "NavyBlue"))))
   '(font-lock-variable-name-face ((t (:foreground "DarkCyan"))))
   '(font-lock-function-name-face ((t (:foreground "DarkCyan"))))
   '(font-lock-builtin-face ((t (:foreground "NavyBlue"))))

   `(hl-line ((t (:background ,line))))
   `(highline-face ((t (:background ,line))))
   `(show-paren-match ((t (:background ,selection))))
   `(show-paren-match-face ((t (:background ,selection))))
   `(region ((t (:background ,selection))))
   `(highlight ((t (:background ,selection))))
   '(secondary-selection ((t (:background "#a8a25f"))))
   `(line-number ((t (:background ,paper :foreground "grey45"))))
   `(line-number-current-line ((t (:background ,paper :foreground ,ink :weight bold))))
   `(widget-field-face ((t (:background ,field))))
   `(widget-single-line-field-face ((t (:background ,field))))

   ;; macOS Terminal's standard ANSI colours, for terminals (vterm's
   ;; colour faces inherit these)
   '(term-color-black ((t (:foreground "#000000" :background "#000000"))))
   '(term-color-red ((t (:foreground "#990000" :background "#990000"))))
   '(term-color-green ((t (:foreground "#00a600" :background "#00a600"))))
   '(term-color-yellow ((t (:foreground "#999900" :background "#999900"))))
   '(term-color-blue ((t (:foreground "#0000b2" :background "#0000b2"))))
   '(term-color-magenta ((t (:foreground "#b200b2" :background "#b200b2"))))
   '(term-color-cyan ((t (:foreground "#00a6b2" :background "#00a6b2"))))
   '(term-color-white ((t (:foreground "#bfbfbf" :background "#bfbfbf"))))
   '(term-color-bright-black ((t (:foreground "#666666" :background "#666666"))))
   '(term-color-bright-red ((t (:foreground "#e50000" :background "#e50000"))))
   '(term-color-bright-green ((t (:foreground "#00d900" :background "#00d900"))))
   '(term-color-bright-yellow ((t (:foreground "#e5e500" :background "#e5e500"))))
   '(term-color-bright-blue ((t (:foreground "#0000ff" :background "#0000ff"))))
   '(term-color-bright-magenta ((t (:foreground "#e500e5" :background "#e500e5"))))
   '(term-color-bright-cyan ((t (:foreground "#00e5e5" :background "#00e5e5"))))
   '(term-color-bright-white ((t (:foreground "#e5e5e5" :background "#e5e5e5"))))))

;;;###autoload
(when load-file-name
  (add-to-list 'custom-theme-load-path
               (file-name-as-directory (file-name-directory load-file-name))))

(provide-theme 'clodhopper-terminal)

;;; clodhopper-terminal-theme.el ends here
