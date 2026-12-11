#!/usr/bin/env -S guile -L . -L lib -s
!#
;;; nyc.scm --- content checks for the Org sources -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Usage: bin/nyc.scm doctor [root]
;;;
;;; Replaces `bin/nyc doctor` now that the content is Org.  The Perl tool
;;; remains for the Markdown era; this one checks docs/.

(use-modules (ice-9 format)
             (ice-9 match)
             (nyc)
             (srfi srfi-1))

(define (usage)
  (format (current-error-port)
          "usage: nyc.scm doctor [root]~%")
  (exit 2))

(define (doctor root)
  (let* ((files (org-files root))
         (issues (append-map check-file files)))
    (if (null? issues)
        (begin
          (format #t "nyc: ~a Org files clean~%" (length files))
          (exit 0))
        (begin
          (for-each (lambda (issue) (format (current-error-port) "~a~%" issue))
                    issues)
          (format (current-error-port) "nyc: ~a issue(s)~%" (length issues))
          (exit 1)))))

(match (cdr (command-line))
  (("doctor") (doctor "docs"))
  (("doctor" root) (doctor root))
  (_ (usage)))
