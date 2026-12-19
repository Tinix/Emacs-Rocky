;;; completion-test.el --- TAB completion tests -*- lexical-binding: t; -*-
;;
;; Runs inside a real Doom session (so every mode keymap is in play).
;; Use test/run-completion-tests.sh.

(require 'ert)
(require 'cl-lib)

(defvar completion-test-languages
  '((elixir . "sample.ex")
    (heex   . "sample.html.heex")
    (ruby   . "sample.rb")
    (rails  . "app/models/user.rb")
    (python . "sample.py")
    (kotlin . "sample.kt")
    (gleam  . "sample.gleam")
    (rust   . "sample.rs")
    (go     . "sample.go"))
  "Language name and sample file.  Add Java here when it is supported.")

(defvar completion-test-dir (make-temp-file "completion-test" t))

;; Tests must not depend on installed language servers.
(advice-add 'lsp! :override #'ignore)
(advice-add 'eglot-ensure :override #'ignore)
;; Never block on questions such as "install this grammar now?".
(advice-add 'y-or-n-p :override #'ignore)

(defun completion-test--capf (words)
  "A `completion-at-point' function offering WORDS."
  (lambda ()
    (let ((bounds (or (bounds-of-thing-at-point 'symbol) (cons (point) (point)))))
      (list (car bounds) (cdr bounds) words))))

(defun completion-test--type (keys)
  (execute-kbd-macro (kbd keys)))

(defmacro completion-test--with-file (file &rest body)
  (declare (indent 1))
  `(let ((path (expand-file-name ,file completion-test-dir)))
     (make-directory (file-name-directory path) t)
     (write-region "" nil path nil 'quiet)
     (let ((buffer (find-file-noselect path)))
       (unwind-protect
           (progn
             (switch-to-buffer buffer)
             (delete-other-windows)
             (corfu-mode 1)
             (evil-insert-state)
             ,@body)
         (when (bound-and-true-p completion-in-region-mode) (corfu-quit))
         (with-current-buffer buffer (set-buffer-modified-p nil))
         (kill-buffer buffer)))))

(defun completion-test--open-popup (before after words)
  "Insert BEFORE and AFTER, leave point between them and open Corfu on WORDS."
  (erase-buffer)
  (insert before)
  (save-excursion (insert after))
  (setq-local completion-at-point-functions (list (completion-test--capf words)))
  (completion-test--type "C-SPC")
  (should (bound-and-true-p corfu--candidates)))

(defun completion-test--line ()
  (buffer-substring-no-properties (line-beginning-position) (line-end-position)))

(defun completion-test--define (name body)
  (let ((symbol (intern name)))
    (ert-set-test symbol (make-ert-test :name symbol :body body))))

(dolist (language completion-test-languages)
  (pcase-let ((`(,name . ,file) language))
    (completion-test--define
     (format "completion-%s-single-tab-accepts" name) (lambda ()
              (completion-test--with-file file
                (completion-test--open-popup "conf" "" '("configure" "confirmation"))
                (let ((expected (car corfu--candidates)))
                  (completion-test--type "TAB")
                  (should (equal (completion-test--line) (substring-no-properties expected)))
                  (should (= (point) (line-end-position)))
                  (should-not completion-in-region-mode)))))
    (completion-test--define
     (format "completion-%s-mid-line" name) (lambda ()
              (completion-test--with-file file
                (completion-test--open-popup "x = conf" " + tail" '("configure" "confirmation"))
                (let ((expected (substring-no-properties (car corfu--candidates))))
                  (completion-test--type "TAB")
                  (should (equal (completion-test--line) (concat "x = " expected " + tail")))
                  (should (= (current-column) (+ 4 (length expected))))))))
    (completion-test--define
     (format "completion-%s-tab-without-suggestion" name) (lambda ()
              (completion-test--with-file file
                (erase-buffer)
                (setq-local completion-at-point-functions nil)
                (should-not (eq (key-binding (kbd "TAB")) '+my/corfu-accept))
                (completion-test--type "TAB")
                (should (string-blank-p (buffer-string)))
                (should (eq (current-buffer) (window-buffer (selected-window)))))))))

;;; Servers that deliver the insertion through a completion item command

(defmacro completion-test--with-server (advertised &rest body)
  "Run BODY against a fake server that behaves like JetBrains kotlin-lsp.
The item carries an empty text edit; the word is only inserted when the
client runs the item command.  ADVERTISED lists the server commands."
  (declare (indent 1))
  `(let ((executed nil))
     (cl-letf (((symbol-function 'eglot-current-server) (lambda () 'fake))
               ((symbol-function 'eglot--current-server-or-lose) (lambda () 'fake))
               ((symbol-function 'eglot-server-capable)
                (lambda (&rest keys)
                  (pcase keys
                    ('(:completionProvider) '(:triggerCharacters ["."]))
                    ('(:executeCommandProvider :commands) ,advertised))))
               ((symbol-function 'eglot--CompletionParams) #'ignore)
               ((symbol-function 'eglot--signal-textDocument/didChange) #'ignore)
               ((symbol-function 'eglot--request)
                (lambda (_server method &rest _)
                  (pcase method
                    (:textDocument/completion
                     (let* ((here (list :line (1- (line-number-at-pos))
                                        :character (current-column)))
                            (range (list :start here :end here)))
                       (vconcat
                        (mapcar (lambda (label)
                                  (list :label label :sortText label
                                        :textEdit (list :newText "" :range range)
                                        :command (list :title "Apply Completion"
                                                       :command "server.apply"
                                                       :arguments (vector label))))
                                '("import" "important")))))
                    (:workspace/executeCommand
                     (setq executed t)
                     (insert "ort "))))))
       ,@body)))

(defun completion-test--accept-from-server ()
  (erase-buffer)
  (insert "imp")
  (setq-local completion-at-point-functions (list #'eglot-completion-at-point))
  (completion-test--type "C-SPC")
  (should (bound-and-true-p corfu--candidates))
  (completion-test--type "TAB"))

(ert-deftest completion-server-command-is-executed ()
  (require 'eglot)
  (completion-test--with-file "server.kt"
    (completion-test--with-server ["server.apply"]
      (completion-test--accept-from-server)
      (should executed)
      (should (equal (completion-test--line) "import "))
      (should (= (point) (line-end-position))))))

(ert-deftest completion-client-side-command-is-not-sent ()
  (require 'eglot)
  (completion-test--with-file "server.rs"
    (completion-test--with-server []
      (completion-test--accept-from-server)
      (should-not executed)
      (should (equal (completion-test--line) "imp")))))

(ert-deftest completion-c-n-then-typing-keeps-the-word ()
  (completion-test--with-file "keys.kt"
    (erase-buffer)
    (insert "conf")
    (setq-local completion-at-point-functions
                (list (completion-test--capf '("configure" "confirmation"))))
    (completion-test--type "C-n")
    (should (bound-and-true-p corfu--candidates))
    (let ((expected (substring-no-properties (nth corfu--index corfu--candidates))))
      (completion-test--type "SPC")
      (should (equal (completion-test--line) (concat expected " "))))))

(ert-deftest completion-c-n-then-tab-runs-server-command ()
  (require 'eglot)
  (completion-test--with-file "keys-server.kt"
    (completion-test--with-server ["server.apply"]
      (erase-buffer)
      (insert "imp")
      (setq-local completion-at-point-functions (list #'eglot-completion-at-point))
      (completion-test--type "C-n")
      (completion-test--type "TAB")
      (should executed)
      (should (equal (completion-test--line) "import ")))))

(ert-deftest completion-c-n-twice-then-tab-accepts-second ()
  (completion-test--with-file "cycle.kt"
    (erase-buffer)
    (insert "conf")
    (setq-local completion-at-point-functions
                (list (completion-test--capf '("configure" "confirmation"))))
    (completion-test--type "C-n")
    (completion-test--type "C-n")
    (should (equal corfu--index 1))
    (let ((expected (substring-no-properties (nth 1 corfu--candidates))))
      (completion-test--type "TAB")
      (should (equal (buffer-string) expected))
      (should (= (point) (point-max))))))

(defun completion-test-run ()
  (let ((report (getenv "COMPLETION_TEST_REPORT")))
    (unwind-protect
        (let ((stats (ert-run-tests
                      "^completion-"
                      (lambda (event &rest args)
                        (when (eq event 'test-started)
                          (write-region (format "run  %s\n" (ert-test-name (nth 1 args)))
                                        nil report t 'quiet))
                        (when (eq event 'test-ended)
                          (let ((result (nth 2 args)))
                            (write-region
                             (format "%s %s%s\n"
                                     (if (ert-test-result-expected-p (nth 1 args) result) "ok  " "FAIL")
                                     (ert-test-name (nth 1 args))
                                     (if (ert-test-result-with-condition-p result)
                                         (format "  %.200S" (ert-test-result-with-condition-condition result))
                                       ""))
                             nil report t 'quiet)))))))
          (write-region (format "DONE total=%d unexpected=%d\n"
                                (ert-stats-total stats)
                                (ert-stats-completed-unexpected stats))
                        nil report t 'quiet))
      (delete-directory completion-test-dir t)
      (let (kill-emacs-query-functions) (kill-emacs)))))

(run-with-timer 5 nil #'completion-test-run)
;;; completion-test.el ends here
