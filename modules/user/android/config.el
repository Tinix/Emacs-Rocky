;;; user/android/config.el -*- lexical-binding: t; -*-
;;
;; Android / Kotlin development without Android Studio:
;;   - kotlin-ts-mode (tree-sitter), falling back to kotlin-mode
;;   - JetBrains kotlin-lsp through eglot
;;   - nxml-mode for layouts and AndroidManifest.xml
;;   - Gradle, emulator, adb and logcat commands under SPC A
;;
;; See docs/emacs-setup.md in the Android project for the full key list.

;;; ------------------------------------------------------------------
;;; Settings
;;; ------------------------------------------------------------------

(defgroup +android nil
  "Android development from Emacs."
  :group 'tools
  :prefix "+android-")

(defcustom +android-sdk-dir
  (or (getenv "ANDROID_HOME") (expand-file-name "~/Android/Sdk"))
  "Android SDK root."
  :type 'directory)

(defcustom +android-java-home "/usr/lib/jvm/java-21-openjdk-amd64"
  "JDK used to run Gradle when JAVA_HOME is not set in the environment."
  :type 'directory)

(defcustom +android-default-avd "HidraWare_API37"
  "AVD offered first by `+android/emulator-start'."
  :type 'string)

(defcustom +android-app-module "app"
  "Gradle module that holds the application."
  :type 'string)

(defcustom +android-application-id nil
  "Application id of the app. When nil it is read from the module's build file.
Can be set per project in .dir-locals.el."
  :type '(choice (const nil) string)
  :safe #'stringp)

(defcustom +android-kotlin-lsp-command '("kotlin-lsp" "--stdio")
  "Command that starts the Kotlin language server in stdio mode."
  :type '(repeat string))

(defcustom +android-kotlin-grammar-source
  '(kotlin "https://github.com/fwcd/tree-sitter-kotlin" "main")
  "Tree-sitter Kotlin grammar recipe.
`kotlin-ts-mode' needs node types added after release 0.3.8; the main branch is
still ABI 14, which Emacs 30 supports."
  :type 'sexp)

;;; ------------------------------------------------------------------
;;; Environment (GUI Emacs may not inherit the shell variables)
;;; ------------------------------------------------------------------

(unless (getenv "ANDROID_HOME")
  (setenv "ANDROID_HOME" +android-sdk-dir))
(unless (or (getenv "JAVA_HOME") (not (file-directory-p +android-java-home)))
  (setenv "JAVA_HOME" +android-java-home))

(dolist (dir (list (expand-file-name "~/.local/bin")
                   (expand-file-name "emulator" +android-sdk-dir)
                   (expand-file-name "platform-tools" +android-sdk-dir)
                   (expand-file-name "cmdline-tools/latest/bin" +android-sdk-dir)))
  (when (and (file-directory-p dir) (not (member dir exec-path)))
    (add-to-list 'exec-path dir)
    (setenv "PATH" (concat dir path-separator (getenv "PATH")))))

;;; ------------------------------------------------------------------
;;; Kotlin major mode
;;; ------------------------------------------------------------------

;; Doom points `user-emacs-directory' at the profile cache; keep grammars in
;; the profile data dir instead (same place as Doom's :tools tree-sitter).
(defvar +android-treesit-dir (doom-profile-data-dir t "tree-sitter")
  "Where the Kotlin grammar is installed and loaded from.")

;; Set right away: `treesit-language-available-p' is built into Emacs and does
;; not load the treesit library, so waiting for it would hide the grammar from
;; the first Kotlin file opened in a session.
(add-to-list 'treesit-extra-load-path +android-treesit-dir)

(after! treesit
  (add-to-list 'treesit-language-source-alist +android-kotlin-grammar-source))

(defun +android/install-kotlin-grammar ()
  "Download and compile the Kotlin tree-sitter grammar."
  (interactive)
  (require 'treesit)
  (add-to-list 'treesit-language-source-alist +android-kotlin-grammar-source)
  (treesit-install-language-grammar 'kotlin +android-treesit-dir))

(defun +android-kotlin-mode ()
  "Use `kotlin-ts-mode' when the grammar is installed, else `kotlin-mode'."
  (interactive)
  (if (and (fboundp 'treesit-language-available-p)
           (treesit-language-available-p 'kotlin))
      (kotlin-ts-mode)
    (message "Kotlin grammar missing: using kotlin-mode (M-x +android/install-kotlin-grammar)")
    (kotlin-mode)))

;; Pushed to the front so it wins over the packages' own autoloaded entries.
(add-to-list 'auto-mode-alist '("\\.kts?\\'" . +android-kotlin-mode))

(after! kotlin-ts-mode
  (setq-default kotlin-ts-mode-indent-offset 2))

;;; ------------------------------------------------------------------
;;; LSP: JetBrains kotlin-lsp via eglot
;;; ------------------------------------------------------------------

(set-eglot-client! '(kotlin-ts-mode kotlin-mode) +android-kotlin-lsp-command)

(defun +android-kotlin-eglot-setup-h ()
  "Project import (Gradle sync) is slow on first start: connect asynchronously."
  (setq-local eglot-sync-connect nil
              eglot-connect-timeout 600))

(dolist (mode '(kotlin-ts-mode kotlin-mode))
  (add-hook (intern (format "%s-hook" mode)) #'+android-kotlin-eglot-setup-h)
  (add-hook (intern (format "%s-local-vars-hook" mode)) #'lsp! 'append))

(defun +android/diagnostics ()
  "List the buffer's diagnostics with whichever checker is active."
  (interactive)
  (if (bound-and-true-p flycheck-mode)
      (flycheck-list-errors)
    (flymake-show-buffer-diagnostics)))

;;; ------------------------------------------------------------------
;;; XML: layouts and AndroidManifest.xml
;;; ------------------------------------------------------------------

(defun +android-nxml-setup-h ()
  "Android XML style: 4-space indentation."
  (when (+android-project-root)
    (setq-local nxml-child-indent 4
                nxml-attribute-indent 4)))

(add-hook 'nxml-mode-hook #'+android-nxml-setup-h)

(defun +android/xml-format-buffer ()
  "Reformat the current XML buffer with xmllint."
  (interactive)
  (unless (executable-find "xmllint")
    (user-error "xmllint not found"))
  (let ((point (point)))
    (shell-command-on-region (point-min) (point-max) "xmllint --format -" nil t
                             "*android: xmllint errors*")
    (goto-char (min point (point-max)))))

;;; ------------------------------------------------------------------
;;; Project helpers
;;; ------------------------------------------------------------------

(defun +android-project-root ()
  "Directory of the nearest gradlew, or nil."
  (when-let ((dir (locate-dominating-file
                   (or buffer-file-name default-directory) "gradlew")))
    (file-name-as-directory (expand-file-name dir))))

(defun +android--root ()
  (or (+android-project-root)
      (user-error "Not inside a Gradle project (no gradlew found)")))

(defun +android-application-id ()
  "Application id from `+android-application-id' or the module build file."
  (or +android-application-id
      (let* ((root (+android--root))
             (file (seq-find #'file-exists-p
                             (list (expand-file-name
                                    (concat +android-app-module "/build.gradle.kts") root)
                                   (expand-file-name
                                    (concat +android-app-module "/build.gradle") root)))))
        (when file
          (with-temp-buffer
            (insert-file-contents file)
            (when (re-search-forward
                   "applicationId\\s-*=?\\s-*[\"']\\([^\"']+\\)[\"']" nil t)
              (match-string 1)))))
      (read-string "Application id: ")))

;;; ------------------------------------------------------------------
;;; Gradle
;;; ------------------------------------------------------------------

(after! compile
  (define-compilation-mode +android-gradle-mode "Gradle"
    "Compilation mode for Gradle and adb output."
    (setq-local compilation-scroll-output 'first-error))

  ;; Kotlin compiler output: "e: file:///abs/path/File.kt:12:5 message"
  (add-to-list 'compilation-error-regexp-alist-alist
               '(kotlin-gradle
                 "^\\(?:\\(w\\)\\|e\\): file://\\([^:\n]+\\):\\([0-9]+\\):\\([0-9]+\\) "
                 2 3 4 (1)))
  (add-to-list 'compilation-error-regexp-alist 'kotlin-gradle))

(defvar +android-serial nil
  "Serial of the device or emulator chosen for adb and install commands.")

(defun +android--devices ()
  "Serials of the connected devices that are ready."
  (let (serials)
    (dolist (line (ignore-errors (process-lines "adb" "devices")))
      (when (string-match "\\`\\(\\S-+\\)\tdevice\\'" line)
        (push (match-string 1 line) serials)))
    (nreverse serials)))

(defun +android--device-label (serial)
  "SERIAL plus its AVD name when it is an emulator."
  (let ((avd (and (string-prefix-p "emulator-" serial)
                  (car (ignore-errors
                         (process-lines "adb" "-s" serial "emu" "avd" "name"))))))
    (if avd (format "%s (%s)" serial (string-trim avd)) serial)))

(defun +android/select-device ()
  "Choose the device used by install, launch and logcat commands."
  (interactive)
  (let* ((serials (or (+android--devices) (user-error "No device connected")))
         (choices (mapcar (lambda (s) (cons (+android--device-label s) s)) serials)))
    (setq +android-serial
          (cdr (assoc (completing-read "Device: " choices nil t) choices)))
    (message "Android device: %s" +android-serial)
    +android-serial))

(defun +android--serial ()
  "Chosen device if still connected, the only device, or ask."
  (let ((serials (+android--devices)))
    (cond ((null serials) (user-error "No device connected (SPC A e starts the emulator)"))
          ((member +android-serial serials) +android-serial)
          ;; Only pick silently when no device was chosen before.
          ((and (null +android-serial) (null (cdr serials)))
           (setq +android-serial (car serials)))
          (t (+android/select-device)))))

(defmacro +android--with-device (&rest body)
  "Run BODY with ANDROID_SERIAL set, so adb and Gradle target one device."
  `(let ((process-environment
          (cons (concat "ANDROID_SERIAL=" (+android--serial)) process-environment)))
     ,@body))

(defun +android--run (label command &optional device)
  "Run shell COMMAND at the project root in buffer *android: LABEL*.
With DEVICE non-nil, target the selected device."
  (let ((default-directory (+android--root)))
    (if device
        (+android--with-device
         (compilation-start command #'+android-gradle-mode
                            (lambda (_) (format "*android: %s*" label))))
      (compilation-start command #'+android-gradle-mode
                         (lambda (_) (format "*android: %s*" label))))))

(defun +android/gradle (task &optional device)
  "Run an arbitrary Gradle TASK. With DEVICE, target the selected device."
  (interactive "sGradle task(s): ")
  (+android--run task (concat "./gradlew --console=plain " task) device))

(defun +android/build ()
  "./gradlew assembleDebug"
  (interactive)
  (+android/gradle "assembleDebug"))

(defun +android/install ()
  "./gradlew installDebug"
  (interactive)
  (+android/gradle "installDebug" t))

(defun +android/test ()
  "Local unit tests: ./gradlew testDebugUnitTest"
  (interactive)
  (+android/gradle "testDebugUnitTest"))

(defun +android/test-connected ()
  "Instrumented tests on the running device: ./gradlew connectedDebugAndroidTest"
  (interactive)
  (+android/gradle "connectedDebugAndroidTest" t))

(defun +android/lint ()
  "./gradlew lintDebug"
  (interactive)
  (+android/gradle "lintDebug"))

(defun +android/clean ()
  "./gradlew clean"
  (interactive)
  (+android/gradle "clean"))

;;; ------------------------------------------------------------------
;;; Emulator and adb
;;; ------------------------------------------------------------------

(defun +android--launch-command (app-id)
  "Shell command that starts APP-ID's launcher activity."
  (format (concat "adb shell am start -W -n \"$(adb shell cmd package resolve-activity"
                  " --brief -c android.intent.category.LAUNCHER %s | tail -n 1 | tr -d '\\r')\"")
          (shell-quote-argument app-id)))

(defun +android/emulator-start (avd)
  "Start the emulator with AVD in the background."
  (interactive
   (let ((avds (process-lines "emulator" "-list-avds")))
     (list (completing-read "AVD: " avds nil t nil nil
                            (car (member +android-default-avd avds))))))
  ;; Detached with setsid so the emulator keeps running when Emacs exits.
  (let ((log (expand-file-name (format "android-emulator-%s.log" avd)
                               temporary-file-directory)))
    (call-process-shell-command
     (format "setsid -f %s -avd %s > %s 2>&1 < /dev/null"
             (shell-quote-argument (or (executable-find "emulator")
                                       (user-error "emulator not found")))
             (shell-quote-argument avd)
             (shell-quote-argument log)))
    (message "Emulator %s starting (log: %s)" avd log)))

(defun +android/devices ()
  "List connected devices."
  (interactive)
  (+android--run "devices" "adb devices -l"))

(defun +android/launch ()
  "Start the app on the connected device."
  (interactive)
  (+android--run "launch" (+android--launch-command (+android-application-id)) t))

(defun +android/run ()
  "Install the debug build and start it: installDebug, then launch."
  (interactive)
  (let ((app-id (+android-application-id)))
    (+android--run "run" (concat "./gradlew --console=plain installDebug && "
                                 (+android--launch-command app-id))
                    t)))

(defun +android/stop ()
  "Force-stop the app."
  (interactive)
  (+android--run "stop" (format "adb shell am force-stop %s"
                                (shell-quote-argument (+android-application-id)))
                  t))

;;; ------------------------------------------------------------------
;;; Logcat filtered by the app's PID
;;; ------------------------------------------------------------------

(defvar +android-logcat-font-lock-keywords
  (let ((prefix "^[0-9-]+ [0-9:.]+ +[0-9]+ +[0-9]+ "))
    `((,(concat prefix "[EF] .*$") . 'error)
      (,(concat prefix "W .*$") . 'warning)
      (,(concat prefix "\\(I\\) ") 1 'success)
      (,(concat prefix "\\([DV]\\) ") 1 'shadow)))
  "Highlight logcat (threadtime format) lines by priority.")

(define-derived-mode +android-logcat-mode special-mode "Logcat"
  "Major mode for app logcat buffers."
  (setq-local font-lock-defaults '(+android-logcat-font-lock-keywords t))
  (setq-local truncate-lines t))

(defun +android--logcat-filter (proc string)
  "Append STRING to PROC's buffer, following the end if point was there."
  (when (buffer-live-p (process-buffer proc))
    (with-current-buffer (process-buffer proc)
      (let* ((inhibit-read-only t)
             (windows (seq-filter (lambda (w) (= (window-point w) (point-max)))
                                  (get-buffer-window-list nil nil t)))
             (follow (= (point) (point-max))))
        (save-excursion
          (goto-char (point-max))
          (insert (string-replace "\r" "" string)))
        (when follow (goto-char (point-max)))
        (dolist (w windows) (set-window-point w (point-max)))))))

(defun +android/logcat ()
  "Show logcat for the running app (filtered by PID) in a buffer.
Run it again after the app restarts: the PID changes."
  (interactive)
  (+android--with-device
   (+android--logcat-start)))

(defun +android--logcat-start ()
  (let* ((serial (getenv "ANDROID_SERIAL"))
         (app-id (+android-application-id))
         (pid (string-trim
               (shell-command-to-string
                (format "adb shell pidof -s %s" (shell-quote-argument app-id)))))
         (name (format "*android-logcat: %s*" app-id))
         (buf (get-buffer-create name)))
    (unless (string-match-p "\\`[0-9]+\\'" pid)
      (user-error "%s is not running (SPC A r to install and start it)" app-id))
    (when-let ((old (get-buffer-process buf)))
      (delete-process old))
    (with-current-buffer buf
      (+android-logcat-mode)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "--- logcat %s on %s (pid %s) ---\n" app-id serial pid))))
    (make-process :name "android-logcat"
                  :buffer buf
                  :command (list "adb" "logcat" "-v" "threadtime" (concat "--pid=" pid))
                  :filter #'+android--logcat-filter
                  :noquery t)
    (pop-to-buffer buf)))

(defun +android/logcat-clear ()
  "Clear the device log buffer."
  (interactive)
  (+android--with-device (call-process "adb" nil nil nil "logcat" "-c"))
  (message "logcat cleared"))

;;; ------------------------------------------------------------------
;;; Keys: SPC A (global) and SPC m (local leader in Kotlin/XML buffers)
;;; ------------------------------------------------------------------

(map! :leader
      (:prefix-map ("A" . "android")
       :desc "Build (assembleDebug)"   "b" #'+android/build
       :desc "Install (installDebug)"  "i" #'+android/install
       :desc "Run (install + launch)"  "r" #'+android/run
       :desc "Launch app"              "l" #'+android/launch
       :desc "Stop app"                "s" #'+android/stop
       :desc "Unit tests"              "t" #'+android/test
       :desc "Instrumented tests"      "T" #'+android/test-connected
       :desc "Lint (lintDebug)"        "L" #'+android/lint
       :desc "Clean"                   "c" #'+android/clean
       :desc "Gradle task..."          "g" #'+android/gradle
       :desc "Start emulator"          "e" #'+android/emulator-start
       :desc "Devices"                 "d" #'+android/devices
       :desc "Select device"           "D" #'+android/select-device
       :desc "Logcat (app)"            "o" #'+android/logcat
       :desc "Clear logcat"            "O" #'+android/logcat-clear))

(map! :after kotlin-ts-mode
      :map kotlin-ts-mode-map
      :localleader
      :desc "Rename"           "r" #'eglot-rename
      :desc "Format buffer"    "f" #'eglot-format-buffer
      :desc "Code actions"     "a" #'eglot-code-actions
      :desc "Organize imports" "i" #'eglot-code-action-organize-imports
      :desc "Diagnostics"      "d" #'+android/diagnostics
      :desc "Restart LSP"      "R" #'eglot-reconnect)

(map! :after kotlin-mode
      :map kotlin-mode-map
      :localleader
      :desc "Rename"           "r" #'eglot-rename
      :desc "Format buffer"    "f" #'eglot-format-buffer
      :desc "Code actions"     "a" #'eglot-code-actions
      :desc "Organize imports" "i" #'eglot-code-action-organize-imports
      :desc "Diagnostics"      "d" #'+android/diagnostics
      :desc "Restart LSP"      "R" #'eglot-reconnect)

(map! :after nxml-mode
      :map nxml-mode-map
      :localleader
      :desc "Format (xmllint)" "f" #'+android/xml-format-buffer)
