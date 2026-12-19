#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; validate.scm --- post-publish guard for public/ -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces tools/validate.ts.  Org has leaked `#+` markers and `@@html:`
;;; fragments into published HTML, and it writes root-relative links as
;;; `file:///path`; this refuses both, then resolves every internal href/src,
;;; every sitemap URL and every service-worker shell URL against public/.
;;;
;;; Only ice-9, SRFI and the local site helpers; no other libraries are needed.

(use-modules (ice-9 format)
             (ice-9 ftw)
             (ice-9 iconv)
             (ice-9 regex)
             (ice-9 textual-ports)
             (site)
             (srfi srfi-1)
             (srfi srfi-13))

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define public "public")

(let loop ((args (cdr (command-line))))
  (when (pair? args)
    (cond
      [(string=? (car args) "--out-dir")
       (unless (pair? (cdr args))
         (format (current-error-port) "validate: --out-dir needs a path\n")
         (exit 2))
       (set! public (cadr args))
       (loop (cddr args))]
      [else
        (format (current-error-port) "validate: unknown option ~a\n" (car args))
        (exit 2)])))

(define (read-public rel)
  (call-with-input-file (string-append public "/" rel) get-string-all))

(define (public-file rel)
  (string-append public "/" rel))

(define (exists? rel)
  (let ((cached (hash-ref exists-cache rel 'unknown)))
    (if (eq? cached 'unknown)
      (let ((result
             (catch #t
                    (lambda ()
                      (eq? (stat:type (stat (public-file rel))) 'regular))
                    (lambda _ #f))))
        (hash-set! exists-cache rel result)
        result)
      cached)))

(define (html-files)
  "Every .html under PUBLIC, relative to it, in filesystem order like Deno."
  (define (walk dir rel acc)
    (let ((port (opendir dir)))
      (let loop ((acc acc))
        (let ((entry (readdir port)))
          (if (eof-object? entry)
            (begin (closedir port) acc)
            (if (member entry '("." ".."))
              (loop acc)
              (let ((path (string-append dir "/" entry))
                    (relpath (string-append rel entry)))
                (cond
                  [(eq? (stat:type (stat path)) 'directory)
                   (loop (walk path (string-append relpath "/") acc))]
                  [(string-suffix? ".html" entry)
                   (loop (cons relpath acc))]
                  [else (loop acc)]))))))))
  (reverse (walk public "" '())))

(define files (html-files))

(define (has-prefix html prefix)
  (let ((hit (string-contains html prefix)))
    (and hit
      (let ((next (+ hit (string-length prefix))))
        (and (< next (string-length html))
          (let ((c (string-ref html next)))
            (and (char>=? c #\a) (char<=? c #\z))))))))

(define (org-block-marker? html)
  (or (has-prefix html "#+begin_") (has-prefix html "#+end_")))

(define (inline-export-marker? html)
  (or (string-contains html "@@html:")
    (and (string-contains html "@@")
      (regexp-exec (make-regexp "@@[^@ \t\r\n]+@@") html))))

(define (file-link? html)
  (or (string-contains html "href=\"file:///")
    (string-contains html "src=\"file:///")))

(define patterns
  (list (cons "org block marker" org-block-marker?)
        (cons "inline export marker" inline-export-marker?)
        (cons "file:// link" file-link?)
        (cons "org subscript" (lambda (html) (string-contains html "<sub>")))
        (cons "raw org source block"
              (lambda (html) (string-contains html "<pre class=\"src src-")))))

(define sitemap-url (make-regexp "<loc>https://urutau-ltd\\.org([^<]*)</loc>"))
(define sw-block (make-regexp "const APP_SHELL_URLS = \\[([^]]*)\\];"))
(define sw-url (make-regexp "\"(/[^\"]*)\""))
(define extension (make-regexp "\\.[a-z0-9]+$" regexp/icase))
(define exists-cache (make-hash-table))
(define ignore-drafts? (equal? (getenv "URUTAU_IGNORE_DRAFTS") "1"))
(define draft-rx
  (make-regexp "^[ \t]*#\\+draft:[ \t]*true[ \t]*$"
               (logior regexp/icase regexp/newline)))

(define (before-char text ch)
  (let ((at (string-index text ch)))
    (if at (substring text 0 at) text)))

(define (hex-digit ch)
  (cond
    [(char-numeric? ch) (- (char->integer ch) (char->integer #\0))]
    [(and (char>=? ch #\a) (char<=? ch #\f))
     (+ 10 (- (char->integer ch) (char->integer #\a)))]
    [(and (char>=? ch #\A) (char<=? ch #\F))
     (+ 10 (- (char->integer ch) (char->integer #\A)))]
    [else #f]))

(define (bytes->utf8 bytes)
  (bytevector->string
   (string->bytevector
    (list->string (map integer->char (reverse bytes)))
    "latin-1")
   "utf-8"))

(define (percent-decode text)
  "decodeURIComponent for the paths this site writes; malformed % is kept."
  (if (string-contains text "%")
    (let ((len (string-length text)))
      (define (hex-at i)
        (and (<= (+ i 2) len)
          (char=? (string-ref text i) #\%)
          (hex-digit (string-ref text (+ i 1)))
          (hex-digit (string-ref text (+ i 2)))
          (+ (* 16 (hex-digit (string-ref text (+ i 1))))
             (hex-digit (string-ref text (+ i 2))))))
      (define (gather i bytes acc)
        (let ((byte (hex-at i)))
          (if byte
            (gather (+ i 3) (cons byte bytes) acc)
            (loop i (cons (bytes->utf8 bytes) acc)))))
      (define (loop i acc)
        (if (>= i len)
          (string-concatenate (reverse acc))
          (if (hex-at i)
            (gather i '() acc)
            (loop (+ i 1) (cons (string (string-ref text i)) acc)))))
      (loop 0 '()))
    text))

(define (ascii-alnum? c)
  (or (and (char>=? c #\a) (char<=? c #\z))
    (and (char>=? c #\A) (char<=? c #\Z))
    (and (char>=? c #\0) (char<=? c #\9))))

(define (has-extension? path)
  (let* ((len (string-length path))
         (dot (string-index-right path #\.)))
    (and dot (< (+ dot 1) len)
      (let loop ((i (+ dot 1)))
        (if (>= i len)
          #t
          (and (ascii-alnum? (string-ref path i))
            (loop (+ i 1))))))))

(define (safe-target? path)
  (not (any (lambda (part) (string=? part ".."))
            (string-split path #\/))))

(define (target-path raw)
  "The file under PUBLIC a site-relative URL should resolve to, or #f."
  (and (string-prefix? "/" raw)
    (not (string-prefix? "//" raw))
    (let* ((url (before-char (before-char raw #\#) #\?))
           (path (catch #t
                        (lambda () (percent-decode (substring url 1)))
                        (lambda _ #f))))
      (and path (safe-target? path)
        (cond
          [(string-null? path) "index.html"]
          [(string-suffix? "/" url) (string-append path "index.html")]
          [(has-extension? path) path]
          [else (string-append path "/index.html")])))))

(define (html-links html)
  (let loop ((href (string-contains html "href=\""))
             (src (string-contains html "src=\""))
             (found '()))
    (let ((at (cond
                [(and href src) (if (< href src) href src)]
                [href href]
                [else src])))
      (if at
        (let* ((is-href (and href (= at href)))
               (start (+ at (if is-href 6 5)))
               (end (string-index html #\" start)))
          (if end
            (loop
             (if is-href
               (string-contains html "href=\"" (+ end 1))
               href)
             (if is-href
               src
               (string-contains html "src=\"" (+ end 1)))
             (cons (substring html start end) found))
            (reverse found)))
        (reverse found)))))

(define (missing-links file html)
  (let loop ((links (html-links html)) (missing '()))
    (if (null? links)
      (reverse missing)
      (let ((raw (car links)))
        (loop (cdr links)
              (if (or (string-null? raw)
                    (string=? raw "#")
                    (string-prefix? "#" raw))
                missing
                (let ((target (target-path raw)))
                  (if (and target (not (exists? target)))
                    (cons (format #f "~a: link ~a" file raw) missing)
                    missing))))))))

(define (missing-sitemap)
  (catch #t
         (lambda ()
           (let ((xml (read-public "sitemap.xml")))
             (let loop ((at 0) (missing (quote ())))
               (let ((match (regexp-exec sitemap-url xml at)))
                 (if match
                   (let* ((url (match:substring match 1))
                          (target (target-path url)))
                     (loop (match:end match 0)
                           (if (and target (exists? target))
                             missing
                             (cons (format #f "sitemap.xml: ~a" url) missing))))
                   (reverse missing))))))
         (lambda _ (list "sitemap.xml: missing"))))

(define (missing-shell)
  (catch #t
         (lambda ()
           (let* ((sw (read-public "sw.js"))
                  (block (regexp-exec sw-block sw))
                  (body (if block (match:substring block 1) "")))
             (let loop ((at 0) (missing (quote ())))
               (let ((match (regexp-exec sw-url body at)))
                 (if match
                   (let* ((url (match:substring match 1))
                          (target (target-path url)))
                     (loop (match:end match 0)
                           (if (and target (exists? target))
                             missing
                             (cons (format #f "sw.js: ~a" url) missing))))
                   (reverse missing))))))
         (lambda _ (list "sw.js: missing"))))

(define (pattern-problems file html)
  (filter-map
   (lambda (pattern)
     (and ((cdr pattern) html)
       (format #f "~a: ~a" file (car pattern))))
   patterns))

(define (public-file-for-url url)
  (cond
    [(string=? url "/") "index.html"]
    [(string-suffix? "/" url)
     (string-append (string-trim url #\/) "index.html")]
    [else (string-trim url #\/)]))

(define (draft-public-files)
  "Public files generated from #+draft: true Org sources when requested."
  (if (not ignore-drafts?)
    '()
    (filter-map
     (lambda (rel)
       (let ((text (call-with-input-file (string-append "content/" rel)
                                         get-string-all)))
         (and (regexp-exec draft-rx text)
           (public-file-for-url (url-of rel)))))
     (org-files))))

(define draft-files (draft-public-files))

(define page-texts
  (map (lambda (file) (cons file (read-public file))) files))

(define (validate-public)
  (append
   (append-map
    (lambda (page)
      (if (member (car page) draft-files)
        '()
        (pattern-problems (car page) (cdr page))))
    page-texts)
   (append-map
    (lambda (page)
      (if (member (car page) draft-files)
        '()
        (missing-links (car page) (cdr page))))
    page-texts)
   (missing-sitemap)
   (missing-shell)))

(define problems (validate-public))

(if (pair? problems)
  (begin
    (for-each (lambda (problem) (display problem) (newline)) problems)
    (format (current-error-port) "validate: ~a artefacts in ~a\n"
            (length problems) public)
    (exit 1))
  (format #t "validate: ~a pages clean~%" (length files)))
;;; validate.scm ends here.
