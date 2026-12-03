;; -*- no-byte-compile: t; -*-
;;; user/android/packages.el

;; Tree-sitter major mode for Kotlin (primary). Same pin as Doom's :lang kotlin.
(package! kotlin-ts-mode :pin "39e30e4cf803910c2f6716efd7a5cd408a9d996b")

;; Regex-based fallback, used only when the Kotlin grammar is not installed.
(package! kotlin-mode :pin "fddd747e5b4736e8b27a147960f369b86179ddff")
