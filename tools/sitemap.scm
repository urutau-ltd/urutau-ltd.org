#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; sitemap.scm --- generate sitemap.xml from the Org tree -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces tools/sitemap.ts.  It uses the same content model as nyc.scm and
;;; emits the URL set with SXML; no HTML parsing is involved.

(use-modules (ice-9 format)
             (ice-9 match)
             (ice-9 regex)
             (nyc)
             (sxml simple)
             (srfi srfi-1)
             (srfi srfi-13)
             (srfi srfi-19))

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define site "https://urutau-ltd.org")
(define out "public/sitemap.xml")

(let loop ((args (cdr (command-line))))
  (match args
    [("--out" path . rest)
     (set! out path)
     (loop rest)]
    [() #t]
    [(flag . _)
     (format (current-error-port) "sitemap: unknown option ~a\n" flag)
     (exit 2)]))

(define (content-path path)
  (if (string-prefix? "content/" path)
    (substring path (string-length "content/"))
    path))

(define (url-of path)
  (let ((p (content-path path)))
    (cond
      [(string=? p "index.org") "/"]
      [(string=? p "404.org") "/404.html"]
      [(string=? p "offline.org") "/offline.html"]
      [(string-prefix? "blog/articles/" p)
       (let* ((rest (substring p (string-length "blog/articles/")))
              (slash (string-index rest #\/))
              (type (substring rest 0 slash))
              (name (string-drop-right (substring rest (+ slash 1)) 4)))
         (string-append "/posts/" type "/" name "/"))]
      [else
        (let ((q (string-drop-right p 4)))
          (if (string-suffix? "/index" q)
            (string-append "/" (string-drop-right q 6) "/")
            (string-append "/" q "/")))])))

(define (mtime path)
  (catch #t (lambda () (stat:mtime (stat path))) (lambda args 0)))

(define (iso seconds)
  (date->string
   (time-utc->date (make-time time-utc 0 seconds))
   "~Y-~m-~dT~H:~M:~S.000Z"))

(define (tags-of entry)
  (let ((raw (keyword-ref (assoc-ref entry 'keys) "keywords")))
    (if raw
      (filter (lambda (value) (not (string-null? value)))
              (map string-trim-both (string-split raw #\,)))
      '())))

(define (author-of entry)
  (or (keyword-ref (assoc-ref entry 'keys) "author") default-author))

(define (site-slug value)
  "Slug with the same rules as slug in tools/site.ts."
  (let* ((folded (string-normalize-nfkd (string-downcase (string-trim value))))
         (bare (string-filter
                (lambda (c)
                  (let ((n (char->integer c)))
                    (not (and (>= n #x300) (<= n #x36f)))))
                folded))
         (kept (string-filter
                (lambda (c)
                  (or (char=? c #\space)
                    (char=? c #\-)
                    (and (char>=? c #\a) (char<=? c #\z))
                    (and (char>=? c #\0) (char<=? c #\9))))
                bare))
         (dashed (string-map (lambda (c) (if (char=? c #\space) #\- c))
                             kept))
         (collapsed (regexp-substitute/global #f "-+" dashed 'pre "-" 'post)))
    (string-trim-both collapsed #\-)))

(define (post-entry? entry)
  (post-path? (assoc-ref entry 'path)))

(define (group entries key)
  (let ((table (make-hash-table)))
    (for-each
     (lambda (entry)
       (for-each
        (lambda (k)
          (hash-set! table k (cons entry (hash-ref table k '()))))
        (key entry)))
     entries)
    table))

(define (latest entries)
  (if (null? entries)
    0
    (apply max (map (lambda (entry) (mtime (assoc-ref entry 'path)))
                    entries))))

(define (hash-values table)
  (let ((out '()))
    (hash-for-each (lambda (key value) (set! out (cons (cons key value) out)))
                   table)
    out))

(define include-drafts?
  (equal? (getenv "URUTAU_DRAFTS") "include"))

(define all
  (filter (lambda (entry)
            (or include-drafts?
              (not (string=? "true" (assoc-ref entry 'draft)))))
          (gather-entries ".")))

(define posts (filter post-entry? all))

;; URL -> lastmod.  Documents first, generated pages afterwards; an existing
;; URL keeps its first (document) value.
(define entries (make-hash-table))

(define (add-entry! url seconds)
  (unless (hash-ref entries url)
    (hash-set! entries url (iso seconds))))

(for-each
 (lambda (entry)
   (let ((url (url-of (assoc-ref entry 'path))))
     (unless (string=? url "/404.html")
       (add-entry! url (mtime (assoc-ref entry 'path))))))
 all)

(define (add-generated! url list)
  (unless (hash-ref entries url)
    (hash-set! entries url (iso (latest list)))))

(add-generated! "/" posts)
(add-generated! "/posts/" posts)
(add-generated! "/wiki/" all)
(add-generated! "/jslicense/" all)

(hash-for-each
 (lambda (tag list)
   (add-generated! (string-append "/tags/" tag "/") list))
 (group posts (lambda (entry) (map site-slug (tags-of entry)))))

(hash-for-each
 (lambda (author list)
   (add-generated! (string-append "/author/" author "/") list))
 (group posts (lambda (entry) (list (site-slug (author-of entry))))))

(for-each
 (lambda (entry)
   (let ((url (url-of (assoc-ref entry 'path))))
     (let ((match (string-match "^/wiki/([^/]+)/$" url)))
       (when match
         (add-generated! (string-append "/wiki/projects/"
                                        (match:substring match 1)
                                        "/")
                         all)))))
 all)

(define ordered
  (sort (hash-values entries)
        (lambda (a b) (string<? (car a) (car b)))))

(define sitemap
  `(*TOP*
    (urlset (@ (xmlns "http://www.sitemaps.org/schemas/sitemap/0.9")
               (xmlns:xhtml "http://www.w3.org/1999/xhtml"))
            ,@(map (lambda (entry)
                     `(url (loc ,(string-append site (car entry)))
                           (lastmod ,(cdr entry))))
                   ordered))))

(call-with-output-file out
                       (lambda (port)
                         (display "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" port)
                         (sxml->xml sitemap port)
                         (newline port)))

(format #t "sitemap: ~a URLs at ~a~%" (length ordered) out)
;;; sitemap.scm ends here.
