;;; nyc-test.scm --- SRFI-64 tests for (nyc) -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Run: guile -L tools/lib tools/tests/nyc-test.scm

(use-modules (ice-9 format)
             (nyc)
             (srfi srfi-1)
             (srfi srfi-64))

(define (document . lines) (string-join lines "\n"))

(test-begin "nyc")

(test-equal "keywords are parsed case-insensitively"
  "Hola"
  (assoc-ref (parse-keywords "#+title: Hola") "title"))

(test-equal "slugs drop accents and punctuation"
  "los-taumaturgos-del-silicio"
  (slugify "Los taumaturgos del silicio"))

(test-equal "slugs remove punctuation like site.ts"
  "foobar"
  (slugify "  foo.bar  "))

(test-equal "slugs trim trailing accented punctuation"
  "acentos"
  (slugify "  ¿Acentos?  "))

(test-equal "slugs collapse hyphens"
  "foo-bar-baz"
  (slugify "foo--bar  baz"))

(test-equal "set-keyword replaces an existing value"
  "#+title: A\n#+draft: true"
  (set-keyword "#+title: A\n#+draft: false" "draft" "true"))

(test-equal "org-body drops the keyword header"
  "* Hola\ncuerpo"
  (org-body "#+title: A\n#+date: 2026-01-01\n\n* Hola\ncuerpo"))

(test-equal "keyword order is reported"
  '("title" "date")
  (keyword-order "#+title: A\n#+date: 2026-01-01"))

(test-equal "keyword values are trimmed"
  "2026-07-30"
  (assoc-ref (parse-keywords "#+date:   2026-07-30  ") "date"))

(test-assert "a plain address is detected"
  (if (plain-email? "escribe a persona@example.org") #t #f))

(test-assert "an encoded address is not a plain one"
  (not (plain-email? "escribe a persona arroba example punto org")))

(test-equal "a document without title is an issue"
  1
  (length (check-text "content/x.org" "sin cabecera")))

(let ((issues (check-text "content/blog/articles/t/x.org" "#+title: T")))
  (test-equal "a post without date is an error"
    1
    (count (lambda (item) (string=? "error" (assoc-ref item 'level)))
           issues)))

(test-equal "a clean post has no issues"
  '()
  (check-text "content/blog/articles/t/x.org"
              (document "#+title: T" "#+description: D"
                        "#+date: 2026-01-01")))

(let ((issues (check-text "content/x.org"
                          (document "#+title: T" "contacto: a@b.co"))))
  (test-equal "a leaked address is reported once" 1 (length issues))
  (test-assert "the leaked address is named"
    (if (string-contains (assoc-ref (car issues) 'message) "a@b.co")
        #t #f)))

(let ((runner (test-runner-current)))
  (test-end "nyc")
  (exit (if (zero? (test-runner-fail-count runner)) 0 1)))
