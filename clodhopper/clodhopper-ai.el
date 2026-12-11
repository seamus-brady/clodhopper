;;; clodhopper-ai.el --- Chat with Claude in Emacs  -*- lexical-binding: t -*-

;;; Commentary:
;;
;; Uses gptel to talk to Claude.  The API key comes from the
;; ANTHROPIC_API_KEY environment variable, or from ~/.authinfo(.gpg)
;; with a line like:
;;
;;   machine api.anthropic.com login apikey password sk-ant-...

;;; Code:

(require 'auth-source)

(use-package gptel :ensure t)
(require 'gptel)

(defcustom clodhopper-model 'claude-opus-5-5
  "The Claude model the Clod uses."
  :type 'symbol
  :group 'clodhopper)

(defcustom clodhopper-chat-buffer "*The Clod*"
  "Name of the chat buffer."
  :type 'string
  :group 'clodhopper)

(defun clodhopper-api-key ()
  "Return the Anthropic API key, or signal an error explaining how to set it."
  (or (let ((key (getenv "ANTHROPIC_API_KEY")))
        (and key (not (string-empty-p key)) key))
      ;; Emacs started from the Dock doesn't see variables from the
      ;; shell profile, so ask the shell once
      (and (fboundp 'exec-path-from-shell-copy-env)
           (memq window-system '(mac ns x))
           (let ((key (ignore-errors
                        (exec-path-from-shell-copy-env "ANTHROPIC_API_KEY"))))
             (and key (not (string-empty-p key)) key)))
      (auth-source-pick-first-password :host "api.anthropic.com")
      (user-error "No Claude API key: see Clod > Set Up Claude API Key")))

(defvar clodhopper-backend
  (gptel-make-anthropic "Claude"
    :stream t
    :key #'clodhopper-api-key)
  "The gptel backend for Claude.")

(setq gptel-backend clodhopper-backend
      gptel-model clodhopper-model
      gptel-default-mode (if (fboundp 'markdown-mode) 'markdown-mode 'text-mode))

(defun clodhopper--selection ()
  "The selected text, or nil."
  (and (use-region-p)
       (buffer-substring-no-properties (region-beginning) (region-end))))

(defun clodhopper--chat (text)
  "Show the chat buffer with TEXT added at the end; return the buffer."
  (let ((buffer (gptel clodhopper-chat-buffer)))
    (with-current-buffer buffer
      (goto-char (point-max))
      (when text
        (unless (bolp) (insert "\n"))
        (insert text)))
    (pop-to-buffer buffer '((display-buffer-in-side-window)
                            (side . right) (window-width . 0.4)))
    buffer))

(defun clodhopper-ask ()
  "Ask the Clod: open the chat, with the selected text quoted in it."
  (interactive)
  (let ((text (clodhopper--selection)))
    (clodhopper--chat (and text (format "```\n%s\n```\n\n" text)))))

(defun clodhopper-explain ()
  "Ask the Clod to explain the selected text."
  (interactive)
  (let ((text (or (clodhopper--selection)
                  (user-error "Select some text first"))))
    (with-current-buffer
        (clodhopper--chat (format "Explain this:\n\n```\n%s\n```\n" text))
      (gptel-send))))

(defun clodhopper-rewrite ()
  "Ask the Clod to rewrite the selected text."
  (interactive)
  (unless (use-region-p) (user-error "Select some text first"))
  (call-interactively #'gptel-rewrite))

(defun clodhopper-api-key-help ()
  "Explain how to give the Clod a Claude API key."
  (interactive)
  (with-help-window "*Clodhopper: API key*"
    (princ "The Clod needs a Claude API key from https://platform.claude.com.

Either add this line to your shell profile (~/.zshrc) and restart Emacs:

  export ANTHROPIC_API_KEY=sk-ant-...

or add this line to ~/.authinfo (or the encrypted ~/.authinfo.gpg):

  machine api.anthropic.com login apikey password sk-ant-...

The Claude Code panel doesn't need this: it uses your Claude Code login.")))

(provide 'clodhopper-ai)

;;; clodhopper-ai.el ends here
