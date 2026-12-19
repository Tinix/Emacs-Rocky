;;; +completion.el -*- lexical-binding: t; -*-
;;
;; Accepting a completion.  Nothing here is language specific: every major
;; mode (and any language added later) goes through the same two pieces.

(require 'seq)

(defun +my/corfu-accept ()
  "Insert the selected Corfu candidate, defaulting to the first one."
  (interactive)
  (when (< corfu--index 0)
    (corfu-next 1))
  (corfu-insert))

(defun +my/corfu-complete-or-next (&optional n)
  "Move N candidates down, opening the menu and selecting the first if closed.
This mirrors C-n in Vim, which completes right away."
  (interactive "p")
  (unless (bound-and-true-p corfu--candidates)
    (completion-at-point))
  (when (bound-and-true-p corfu--candidates)
    (corfu-next n)))

;; Corfu commits the previewed candidate before running any command it does not
;; recognise as its own.  These commands act on the menu, so it must stay open;
;; otherwise the candidate is inserted twice and C-n cannot cycle.
(with-eval-after-load 'corfu
  (dolist (command '(+my/corfu-accept
                     +my/corfu-complete-or-next
                     +my/complete-or-previous))
    (add-to-list 'corfu-continue-commands command)))

;; Some servers (JetBrains kotlin-lsp) send completion items with an empty
;; text edit and do the real insertion in the item's command.  Eglot ignores
;; that command, so accepting the item left the word half typed.

(defun +my/eglot--run-item-command (item)
  "Ask the server to run the command attached to completion ITEM.
Commands the server does not advertise are meant for the editor, not for it,
and are skipped."
  (when-let* ((command (plist-get item :command))
              (server (eglot-current-server))
              ((seq-contains-p
                (eglot-server-capable :executeCommandProvider :commands)
                (plist-get command :command))))
    (eglot-execute server (copy-sequence command))))

(defun +my/eglot-capf-run-command-a (capf)
  "Make the exit function of Eglot's CAPF also run the item command."
  (if-let* ((exit (plist-get (nthcdr 3 capf) :exit-function)))
      (let ((properties (copy-sequence (nthcdr 3 capf))))
        (append
         (seq-take capf 3)
         (plist-put properties :exit-function
                    (lambda (candidate status)
                      (let ((item (get-text-property 0 'eglot--lsp-item candidate)))
                        (funcall exit candidate status)
                        (when (memq status '(finished exact))
                          (+my/eglot--run-item-command item)))))))
    capf))

(with-eval-after-load 'eglot
  (advice-add 'eglot-completion-at-point :filter-return
              #'+my/eglot-capf-run-command-a))
