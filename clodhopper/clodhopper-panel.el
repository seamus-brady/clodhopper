;;; clodhopper-panel.el --- Panels for the chat and terminals  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; A panel is an ordinary window beside (or below) the file windows,
;; so it can be resized, split and closed like any other.  Its buffer
;; has a tab like every other buffer, so it can be switched to, closed
;; and found again with the tabs and menus.

;;; Code:

(defun clodhopper--panel-window (direction)
  "A window already used as a panel on DIRECTION, or nil."
  (seq-find (lambda (w) (eq (window-parameter w 'clodhopper-panel) direction))
            (window-list nil 'no-mini)))

(defun clodhopper--panel-killed ()
  "Close the panels showing the current buffer as it is killed."
  (dolist (window (get-buffer-window-list (current-buffer) nil t))
    (when (and (window-parameter window 'clodhopper-panel)
               (window-deletable-p window))
      (delete-window window))))

(defun clodhopper-panel-show (buffer direction size)
  "Show BUFFER in a panel on DIRECTION (right or below) and select it.
SIZE is the panel's share of the frame width or height.  A second
panel on the right goes under the first, so the file windows keep
their width.  If BUFFER is already showing, just select it."
  (with-current-buffer buffer
    (add-hook 'kill-buffer-hook #'clodhopper--panel-killed nil t))
  (let* ((existing (clodhopper--panel-window direction))
         (window
          (or (get-buffer-window buffer)
              (if (and existing (eq direction 'right))
                  ;; share the existing right panel half and half
                  (let ((new (split-window existing nil 'below)))
                    (set-window-buffer new buffer)
                    new)
                (display-buffer-in-direction
                 buffer
                 `((direction . ,direction)
                   (window . main)
                   (,(if (eq direction 'below) 'window-height 'window-width)
                    . ,size)))))))
    (when window
      (set-window-parameter window 'clodhopper-panel direction)
      (select-window window))
    window))

(defun clodhopper-panel-hide (buffer)
  "Hide BUFFER: close its panels, and show another tab where it is
showing in other windows."
  (dolist (window (get-buffer-window-list buffer nil t))
    (if (and (window-parameter window 'clodhopper-panel)
             (window-deletable-p window))
        (delete-window window)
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
