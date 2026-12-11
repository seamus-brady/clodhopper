;;; clodhopper-panel.el --- Panels for the chat and terminals  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; A panel is an ordinary window beside (or below) the file windows,
;; so it can be resized, split and closed like any other.  It only
;; ever shows its own buffer: opening a file from inside a panel opens
;; it in another window, and panels don't get file tabs.

;;; Code:

;; opening a file or buffer from a panel uses another window rather
;; than failing with "Cannot switch buffers in a dedicated window"
(setq switch-to-buffer-in-dedicated-window 'pop)

(defun clodhopper-panel-buffer (buffer)
  "Mark BUFFER as a panel buffer: no tab bar, not shown as a tab."
  (with-current-buffer buffer
    (setq-local tab-line-exclude t)
    (when (bound-and-true-p tab-line-mode)
      (tab-line-mode -1)))
  buffer)

;; Mousemacs shows the current buffer as a tab even when it is a
;; *special* buffer; leave panels out
(defun clodhopper--not-panel-p (buffer)
  (not (buffer-local-value 'tab-line-exclude buffer)))
(advice-add 'mousemacs-tab-buffer-p :before-while #'clodhopper--not-panel-p)

(defun clodhopper--panel-window (direction)
  "A window already used as a panel on DIRECTION, or nil."
  (seq-find (lambda (w) (eq (window-parameter w 'clodhopper-panel) direction))
            (window-list nil 'no-mini)))

(defun clodhopper-panel-show (buffer direction size)
  "Show BUFFER in a panel on DIRECTION (right or below) and select it.
SIZE is the panel's share of the frame width or height.  A second
panel on the right goes under the first, so the file windows keep
their width.  If BUFFER is already showing, just select it."
  (let* ((existing (clodhopper--panel-window direction))
         (window
          (or (get-buffer-window buffer)
              (if (and existing (eq direction 'right))
                  ;; share the existing right panel half and half
                  (let ((new (split-window existing nil 'below)))
                    (set-window-buffer new (clodhopper-panel-buffer buffer))
                    new)
                (display-buffer-in-direction
                 (clodhopper-panel-buffer buffer)
                 `((direction . ,direction)
                   (window . main)
                   (,(if (eq direction 'below) 'window-height 'window-width)
                    . ,size)))))))
    (when window
      (set-window-parameter window 'clodhopper-panel direction)
      (set-window-dedicated-p window t)
      (select-window window))
    window))

(defun clodhopper-panel-hide (buffer)
  "Hide the panels showing BUFFER."
  (dolist (window (get-buffer-window-list buffer nil t))
    (if (window-deletable-p window)
        (delete-window window)
      ;; it's the only window: show a file buffer in it instead
      (set-window-dedicated-p window nil)
      (switch-to-prev-buffer window 'bury))))

(defun clodhopper-panel-toggle (buffer-name direction size make)
  "Hide the panel showing BUFFER-NAME, or show it on DIRECTION.
SIZE is as for `clodhopper-panel-show'.  MAKE is called to create
the buffer when it doesn't exist; it must return the buffer."
  (let ((buffer (get-buffer buffer-name)))
    (if (and buffer (get-buffer-window buffer))
        (clodhopper-panel-hide buffer)
      (clodhopper-panel-show (or buffer (funcall make)) direction size))))

(provide 'clodhopper-panel)

;;; clodhopper-panel.el ends here
