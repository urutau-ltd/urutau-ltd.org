;;; maak.scm --- Nyctibius build automation, ported from Make to maak
;;; -*- mode: scheme; -*-
;;; SPDX-License-Identifier: GPL-3.0-or-later
;;; Copyright © 2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;;   , _ ,      _    _            _                     _ _      _
;;;  ( o o )    | |  | |          | |                   | | |    | |
;;; /'` ' `'\   | |  | |_ __ _   _| |_ __ _ _   _ ______| | |_ __| |
;;; |'''''''|   | |  | | '__| | | | __/ _` | | | |______| | __/ _` |
;;; |\\'''//|   | |__| | |  | |_| | || (_| | |_| |      | | || (_| |
;;;    """       \____/|_|   \__,_|\__\__,_|\__,_|      |_|\__\__,_|
;;;
;;; This program is free software: you can redistribute it and/or modify
;;; it under the terms of the  GNU General Public License as published by
;;; the Free Software Foundation, either version 3 of the License, or (at
;;; your option) any later version.
;;;
;;; This program is distributed in the hope that it will be useful, but
;;; WITHOUT ANY WARRANTY; without even the implied warranty of
;;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
;;; See the GNU General Public License for more details.
;;;
;;; You should have received a copy of the GNU General Public License
;;; along with this program. If not, see <https://www.gnu.org/licenses/>.
;;;
;;; Commentary:
;;;
;;; The single build system for this repository.  Every task that used to live
;;; in the top-level Makefile and build-system/ now lives here.
;;;
;;; Run it with `maak`, list tasks with `maak --list`, and test without side
;;; effects with `maak -n -- <tasks>`.  `maak env` enters the Guix shell that
;;; provides Deno, Emacs, Guile and the rest.
;;;
;;; NOTE - EVERYTHING MUST BE SELF-CONTAINED IN THIS FILE. DO NOT ADD ANY
;;; IMPORTS OUTSIDE ICE-9 AND MAAK. THIS FILE SHOULD NOT BE SPLIT INTO
;;; MODULES BECAUSE IT WOULD BE A MESS TO CHANGE THE GUILE LOAD PATH
;;; AGAIN!
;;;
;;; Code:
(define-module (maak)
  #:declarative? #t
  #:use-module (maak maak))

;;; maak logs plainly; these are the only colours this file needs, and
;;; NO_COLOR turns them off.
(define %color-enabled? (not (getenv "NO_COLOR")))

;; `maak dev` speaks through tools/dev.scm's [dev] lines and `maak env` hands
;; the terminal to an interactive shell; suppress maak's banner, task header and
;; $ command echoes for those tasks only.
(when (or (member "dev" (command-line)) (member "env" (command-line)))
  (quiet? #t))

(define (paint code)
  (if %color-enabled? code ""))

(define (log-step message . args)
  "Log @var{message} in green; @var{args} are format arguments."
  (apply log-info
         (string-append (paint "\x1b[1;32m") message (paint "\x1b[0m"))
         args))

(define (q str)
  "Wrap @var{str} in double quotes for shell-safe argument passing."
  (string-append "\"" str "\""))

(define %image-tag
  "sl.urutau-ltd.org/urutau-ltd/urutau-ltd:latest")

(define %home
  (or (getenv "HOME") (error "HOME is not set")))

(define %deno-dir
  (string-append %home "/.deno/bin"))

;;; Every JavaScript entry point deno check must see.
(define %deno-sources
  '("tools/assets.js" "tools/fonts.js"
    "tools/highlight.js" "tools/og.js"
    "tools/tests/og.test.js"
    "server.js" "vite.config.js"
    "entry-client.js"))

(define (default)
  "List the available tasks."
  (list-tasks))

(define (help)
  "Show this task list."
  (list-tasks))

(define (shell-quote str)
  "Quote @var{str} for a POSIX shell, single quotes included."
  (let loop ((chars (string->list str)) (out (list "'")))
    (if (null? chars)
      (apply string-append (reverse (cons "'" out)))
      (if (char=? (car chars) #\')
        (loop (cdr chars) (cons "'\\''" out))
        (loop (cdr chars) (cons (string (car chars)) out))))))

(define (env)
  "Enter the Guix development shell with a clean interactive Bash."
  (let ((shell-init
         (string-append
          "export PATH=" (shell-quote %deno-dir) ":\"$PATH\"; "
          "export TERM=xterm-256color; "
          "mkdir -p .cache; "
          "cat > .cache/urutau-env.bash <<'URUTAU_ENV'\n"
          "export HISTFILE=\"$PWD/.cache/urutau-env-history\"\n"
          "export HISTSIZE=10000\n"
          "export HISTFILESIZE=20000\n"
          "export HISTCONTROL=ignoreboth:erasedups\n"
          "export HISTIGNORE='ls:cd:pwd:exit'\n"
          "export PROMPT_COMMAND='history -a'\n"
          "shopt -s histappend checkwinsize\n"
          "bind 'set completion-ignore-case on' 2>/dev/null || true\n"
          "PS1=$'\\[\\033[1;32m\\][urutau-dev]\\[\\033[0m\\] \\w \\$ '\n"
          "alias ls='ls --color=auto'\n"
          "alias ll='ls -alF'\n"
          "alias la='ls -A'\n"
          "URUTAU_ENV\n"
          "exec bash --noprofile --rcfile .cache/urutau-env.bash -i")))
    ($ (list "guix" "shell" "--emulate-fhs" "--container" "--network"
             "--nesting" (string-append "--expose=" %deno-dir)
             "-m" "manifest.scm" "--" "bash" "-c"
             (shell-quote shell-init)))))

(define (publish)
  "Publish the Org sources including drafts, for local preview."
  (log-step "PUBLISHING ORG SOURCES WITH DRAFTS")
  ($ '("guile" "tools/dev.scm" "--publish")))

(define (watch)
  "Republish on every Org change, drafts included."
  (publish)
  (log-step "WATCHING content/, tools/, assets/ AND site.el")
  ($ '("guile" "tools/dev.scm" "--no-serve")))

(define (nyc . args)
  "Run the Guile content manager: maak nyc -- add post \"Title\".
@var{args} are passed to tools/bin/nyc.scm unchanged."
  ($ (append (list "tools/bin/nyc.scm") args)))

(define (genmail . args)
  "Encode, decode or verify a contact challenge with the Guile tool.
@var{args} are passed to tools/genmail.scm unchanged."
  ($ (append (list "tools/genmail.scm") args)))

(define (dev)
  "Publish drafts, watch the Org sources and serve with live reload."
  ($ '("guile" "tools/dev.scm" "--dev")))

(define (serve)
  "Serve the published tree."
  (log-step "SERVING public/ ON :8000")
  ($ '("deno" "task" "serve")))

(define (clean)
  "Remove the generated public/ tree."
  (log-step "REMOVING public/")
  ($ '("rm" "-rf" "public")))

(define (build)
  "Clean, publish the Org sources without drafts and build the client assets."
  (clean)
  (log-step "PUBLISHING ORG SOURCES")
  ($ '("guile" "tools/dev.scm" "--publish" "--no-drafts"))
  (log-step "BUILDING CLIENT ASSETS")
  ($ '("deno" "task" "build"))
  (log-step "WRITING THE LIBREJS TABLE")
  ($ '("deno" "task" "labels"))
  (log-step "CHECKING LINKS AND ARTEFACTS")
  ($ '("deno" "task" "verify")))

(define (harvest)
  "List every DEBT: comment as a Markdown ledger."
  (log-step "HARVESTING DEBT MARKERS")
  ($ '("deno" "task" "harvest_debt")))

(define (lint-scheme)
  "Check Scheme formatting and lint with sift."
  (log-step "CHECKING SCHEME FORMAT AND LINT")
  ($ '("sift" "ci" ".")))

(define (fmt-scheme)
  "Format the Scheme sources with sift."
  (log-step "FORMATTING SCHEME SOURCES")
  ($ '("sift" "format" "--write" ".")))

(define (ci)
  "Run content checks, Guile/sift/Deno checks and tests."
  (log-step "CHECKING CONTENT")
  ($ '("tools/bin/nyc.scm" "doctor"))
  (log-step "TESTING THE GUILECODE")
  ($ '("guile" "-L" "tools/lib" "tools/tests/nyc-test.scm"))
  (lint-scheme)
  (log-step "CHECKING TYPES")
  ($ (cons "deno" (cons "check" %deno-sources)))
  (log-step "LINTING")
  ($ '("deno" "lint"))
  (log-step "CHECKING FORMATTING")
  ($ '("deno" "fmt" "--check"))
  (log-step "RUNNING TESTS")
  ($ '("deno" "test")))

(define (fmt)
  "Format JavaScript and Scheme sources."
  ($ '("deno" "fmt"))
  (fmt-scheme))

(define (lint)
  "Lint the Deno sources."
  ($ '("deno" "lint")))

(define (image)
  "Build the runtime podman image for this site."
  (log-step "BUILDING ~a" %image-tag)
  ($ '("podman" "build" "-t" %image-tag ".")))

(define (compose-up)
  "Bring up the podman compose services."
  (log-step "STARTING THE COMPOSE STACK")
  ($ '("podman" "compose" "up" "-d")))

(define (compose-down)
  "Take down the podman compose services."
  (log-step "STOPPING THE COMPOSE STACK")
  ($ '("podman" "compose" "down")))

(define (compose-restart)
  "Restart the podman compose services."
  (compose-down)
  (compose-up))

(define (oci-run)
  "Run the built image locally on port 8000."
  (log-step "RUNNING ~a ON :8000" %image-tag)
  ($ '("podman" "run" "--rm" "-p" "8000:8000"
       "-e" "URUTAU_PORT=8000" %image-tag)))

(define (push-image)
  "Push the OCI image to the registry."
  (log-step "PUSHING ~a" %image-tag)
  ($ (list "podman" "push" %image-tag)))
;;; maak.scm ends here.
