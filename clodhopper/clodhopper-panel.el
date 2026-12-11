;;; clodhopper-panel.el --- Panels for the chat and terminals  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; A panel is an ordinary window beside (or below) the file windows,
;; so it can be resized, split and closed like any other.  Its buffer
;; has a tab like every other buffer, so it can be switched to, closed
;; and found again with the tabs and menus.

;;; Code:

(defun clodhopper--panel-killed ()
  "Close the panels showing the current buffer as it is killed."
  (dolist (window (get-buffer-window-list (current-buffer) nil t))
    (when (and (window-parameter window 'clodhopper-panel)
               (window-deletable-p window))
      (delete-window window))))

(defun clodhopper-panel-show (buffer direction size)
  "Show BUFFER in a panel on DIRECTION (right or below) and select it.
SIZE is the panel's share of the frame width or height.  If BUFFER
is already showing, just select it."
  (with-current-buffer buffer
    (add-hook 'kill-buffer-hook #'clodhopper--panel-killed nil t))
  (let ((window
         (or (get-buffer-window buffer)
             (display-buffer-in-direction
              buffer
              `((direction . ,direction)
                (window . main)
                (,(if (eq direction 'below) 'window-height 'window-width)
                 . ,size))))))
    (when window
      (set-window-parameter window 'clodhopper-panel direction)
      (select-window window))
    window))

(defun clodhopper-panel-switch (window buffer)
  "Show BUFFER in panel WINDOW instead of what it shows now, and select it."
  (with-current-buffer buffer
    (add-hook 'kill-buffer-hook #'clodhopper--panel-killed nil t))
  (set-window-buffer window buffer)
  (select-window window)
  window)

(defun clodhopper-panel-hide (buffer)
  "Hide BUFFER: close its panels, and show another tab where it is
showing in other windows."
  (dolist (window (get-buffer-window-list buffer nil t))
    (if (and (window-parameter window 'clodhopper-panel)
             (window-deletable-p window))
        (delete-window window)
      (switch-to-prev-buffer window 'bury))))

(provide 'clodhopper-panel)

;;; clodhopper-panel.el ends here
