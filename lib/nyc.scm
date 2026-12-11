;;; nyc.scm --- checks for the Org sources -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces the Perl bin/nyc doctor for the content checks that matter now
;;; that the sources are Org: front matter, dates on posts and leaked emails.

(define-module (nyc)
  #:use-module (ice-9 ftw)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 textual-ports)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-1)
  #:export (parse-keywords
            plain-email?
            check-text
            check-file
            org-files))

(define keyword-rx (make-regexp "^#\\+([A-Za-z_]+):[ \t]*(.*)$"))

(define (parse-keywords text)
  "Return an alist of the #+key: value lines in TEXT, keys lowercased."
  (let loop ((lines (string-split text #\newline)) (acc '()))
    (if (null? lines)
        (reverse acc)
        (let ((match (regexp-exec keyword-rx (car lines))))
          (loop (cdr lines)
                (if match
                    (acons (string-downcase (match:substring match 1))
                           (string-trim-both (match:substring match 2))
                           acc)
                    acc))))))

(define email-rx
  (make-regexp "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"))

(define (plain-email? text)
  "True when TEXT contains a literal address, which must be genmail encoded."
  (regexp-exec email-rx text))

(define (check-text path text)
  "Return a list of human readable issues for the Org document in TEXT."
  (let* ((keys (parse-keywords text))
         (title (assoc-ref keys "title"))
         (date (assoc-ref keys "date"))
         (post? (string-contains path "blog/articles/"))
         (email (plain-email? text)))
    (append
     (if (and title (not (string-null? title))) '()
         (list (format #f "~a: missing #+title" path)))
     (if (and post? (or (not date) (string-null? date)))
         (list (format #f "~a: post without #+date" path))
         '())
     (if email
         (list (format #f "~a: plaintext email ~a" path
                       (match:substring email)))
         '()))))

(define (check-file path)
  (check-text path (call-with-input-file path get-string-all)))

(define (org-files root)
  "Every .org file under ROOT, recursively."
  (define (walk dir acc)
    (fold (lambda (entry acc)
            (let ((path (string-append dir "/" entry)))
              (cond ((member entry '("." "..")) acc)
                    ((eq? (stat:type (lstat path)) 'directory)
                     (walk path acc))
                    ((string-suffix? ".org" entry) (cons path acc))
                    (else acc))))
          acc
          (scandir dir)))
  (walk root '()))
