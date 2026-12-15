;;; manifest.scm --- Guix Shell manifest file -*- mode: scheme; -*-
;;;
;;; SPDX-License-Identifier: GPL-3.0-or-later
;;; Copyright © 2025-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;;   , _ ,      _    _            _                     _ _      _
;;;  ( o o )    | |  | |          | |                   | | |    | |
;;; /'` ' `'\   | |  | |_ __ _   _| |_ __ _ _   _ ______| | |_ __| |
;;; |'''''''|   | |  | | '__| | | | __/ _` | | | |______| | __/ _` |
;;; |\\'''//|   | |__| | |  | |_| | || (_| | |_| |      | | || (_| |
;;;    """       \____/|_|   \__,_|\__\__,_|\__,_|      |_|\__\__,_|
;;;
;;; This program is free software: you can redistribute it and/or modify
;;; it under the terms of the GNU General Public License as published by
;;; the Free Software Foundation, either version 3 of the License, or (at
;;; your option) any later version.
;;;
;;; This program is distributed in the hope that it will be useful, but
;;; WITHOUT ANY WARRANTY; without even the implied warranty of
;;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
;;; General Public License for more details.
;;;
;;; You should have received a copy of the GNU General Public License
;;; along with this program. If not, see <https://www.gnu.org/licenses/>.
(use-modules (gnu packages bash)
             (gnu packages base)
             (gnu packages guile)
             (gnu packages guile-xyz)
             (gnu packages linux)
             (guix packages)
             (guix git-download)
             (guix build-system copy)
             (guix build-system guile)
             (guix utils)
             ((guix licenses)
              #:prefix license:)
             (guix gexp))

(define %source
  (dirname (current-filename)))

(define-public maak
  (package
    (name "maak")
    (version "1.4.1")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://sl.urutau-ltd.org/guix-contrib/maak.git")
             (commit (string-append "v" version))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "1jw90v1i8yw2vll4pki2dnx3g0bxp9vr2264x7jq8j5mfrqn3b6p"))))
    (build-system guile-build-system)
    (arguments
     (list
      #:source-directory "src"
      #:modules '((guix build guile-build-system)
                  (guix build utils)
                  (ice-9 match))
      #:phases
      #~(modify-phases %standard-phases
          (add-before 'build 'install-program-files
            (lambda _
              (let ((bin (string-append #$output "/bin"))
                    (share (string-append #$output "/share")))
                (install-file "resources/help.txt"
                              (string-append share "/resources"))
                (install-file "scripts/maak" bin)
                (chmod (string-append bin "/maak") #o755))))
          (add-after 'unpack 'fix-paths
            (lambda* (#:key inputs #:allow-other-keys)
              (for-each (match-lambda
                          [(pattern program format-string)
                           (substitute* "scripts/maak"
                             ((pattern)
                              (format #f format-string
                                      (search-input-file inputs
                                                         (string-append "bin/"
                                                                        program)))))])
                        '(("readlink -f " "readlink" "~s -f ")
                          ("realpath " "realpath" "~s ")
                          ("dirname " "dirname" "~s ")
                          ("getopt " "getopt" "~s ")
                          ("exec guile " "guile" "exec ~s ")))))
          (add-after 'build 'install-completions
            (lambda _
              (for-each (match-lambda
                          [(src-file dest-dir dest-name)
                           (let ((target-dir (string-append #$output dest-dir)))
                             (mkdir-p target-dir)
                             (copy-file src-file
                                        (string-append target-dir "/"
                                                       dest-name)))])
                        '(("scripts/maak-completion.bash"
                           "/share/bash-completion/completions" "maak"))))))))
    (native-inputs (list guile-3.0))
    (inputs (list guile-3.0 bash-minimal coreutils util-linux))
    (home-page "https://github.com/jjba23/maak")
    (synopsis "Command runner à la Make using Guile Scheme")
    (description
     "Maak is a command runner and control plane for your
projects.  It allows you to use the power of Lisp (Guile Scheme) to define
your tasks, build steps, repetitive tasks or other automation.

With Maak you can easily call external shell commands and integrate with
your existing scripts and tools.  It is inspired by the GNU Make utility
but it does away with a lot of the complexity that comes with its history.")
    (license license:expat)))

(define-public guile-veritas
  (package
    (name "guile-veritas")
    (version "1.6.0")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/jjba23/veritas.git")
             (commit (string-append "v" version))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "1lb80y2dks68a2jlr5xix9m8pyqnzwiqiaynbl05p463xxhzs0v7"))))
    (build-system guile-build-system)
    (arguments
     (list #:source-directory "src"))
    (native-inputs (list guile-3.0))
    (propagated-inputs (list guile-fibers guile-json-4))
    (home-page "https://github.com/jjba23/veritas")
    (synopsis "Testing framework for Guile")
    (description
     "Veritas is a testing framework for Guile with an embedded domain
specific language for test suites.")
    (license license:lgpl3+)))

(define-public sift
  (package
    (name "sift")
    (version "1.46.5")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/jjba23/sift.git")
             (commit (string-append "v" version))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "02885h9dfpb4janjjrh0ymllf5vw38nhd32rgdpadvp4jnl4mfrv"))))
    (build-system guile-build-system)
    (arguments
     (list #:source-directory "src"
           #:phases
           #~(modify-phases %standard-phases
               (add-after 'install-documentation 'install-launcher
                 (lambda* (#:key outputs #:allow-other-keys)
                   (let* ((out #$output)
                          (bin (string-append out "/bin"))
                          (site (string-append out
                                               "/share/guile/site/3.0")))
                     (mkdir-p bin)
                     (install-file "bin/sift" bin)
                     (chmod (string-append bin "/sift") #o755)
                     (substitute* (string-append bin "/sift")
                       (("-L \"\\$here/../src\"")
                        (string-append "-L \"" site "\" -C \""
                                       out "/lib/guile/3.0/site-ccache\""))
                       (("exec guile")
                        (string-append
                         "exec " #$(file-append guile-3.0 "/bin/guile"))))))))))
    (native-inputs (list guile-veritas))
    (inputs (list guile-3.0))
    (home-page "https://github.com/jjba23/sift")
    (synopsis "Dialect-aware formatter and linter for Scheme and Lisp dialects")
    (description
     "sift formats and lints Scheme, Racket, Emacs Lisp and Common Lisp without
losing a byte: it reads every comment, blank line and reader prefix into a
node of its own, so formatting is reversible and idempotent, and its
checkers are documented, independently testable and aware of which dialect
they are looking at.")
    (license license:expat)))

(concatenate-manifests (list (specifications->manifest
                              (list
                               "gcc-toolchain"
                               "bash"
                               "coreutils"
                               "findutils"
                               "grep"
                               "sed"
                               "gawk"
                               "diffutils"
                               "ncurses"
                               "emacs"
                               "emacs-evil"
                               "emacs-geiser-guile"
                               "emacs-paredit"
                               "emacs-arei"
                               "flatpak"
                               "nix"
                               "git"
                               "guile-json"
                               "podman"
                               "podman-compose"))
                             (packages->manifest (list maak sift))))
