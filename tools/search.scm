#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; search.scm --- build the static full-text index -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces tools/search.ts.  The index is one JSON array: for every published
;;; document, its metadata and the plain text of `<main>`.  The browser folds
;;; and compares prefixes; this script only extracts text at build time.
;;;
;;; Only ice-9 and SRFI modules: Ubuntu's guile-3.0 has no extra Guile libs.

(use-modules (ice-9 format)
             (ice-9 regex)
             (ice-9 textual-ports)
             (nyc)
             (srfi srfi-1)
             (srfi srfi-13)
             (srfi srfi-19))

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define public "public")

(let loop ((args (cdr (command-line))))
  (when (pair? args)
    (cond
      [(string=? (car args) "--out-dir")
       (unless (pair? (cdr args))
         (format (current-error-port) "search: --out-dir needs a path\n"))
       (set! public (cadr args))
       (loop (cddr args))]
      [else
        (format (current-error-port) "search: unknown option ~a\n" (car args))
        (exit 2)])))

(define out (string-append public "/search.json"))

;;; ------------------------------------------------------------------ documents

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

(define (tags-of keys)
  (if keys
    (let ((raw (keyword-ref keys "keywords")))
      (if raw
        (filter (lambda (value) (not (string-null? value)))
                (map string-trim-both (string-split raw #\,)))
        '()))
    '()))

(define (doc-tags doc) (tags-of (assoc-ref doc 'keys)))

(define (author-of doc)
  (or (keyword-ref (assoc-ref doc 'keys) "author") default-author))

(define (doc path)
  (let* ((text (read-file path))
         (keys (parse-keywords text)))
    (list (cons 'path path)
          (cons 'url (url-of path))
          (cons 'keys keys)
          (cons 'title (or (keyword-ref keys "title") ""))
          (cons 'description (or (keyword-ref keys "description") ""))
          (cons 'date (or (keyword-ref keys "date") ""))
          (cons 'draft (string-downcase
                        (or (keyword-ref keys "draft") "false"))))))

(define (org-paths)
  "Every .org under content/, in the same filesystem order as Deno's readDir."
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
                  [(string-suffix? ".org" entry)
                   (loop (cons (string-append "content/" relpath) acc))]
                  [else (loop acc)]))))))))
  (reverse (walk "content" "" '())))

(define include-drafts?
  (equal? (getenv "URUTAU_DRAFTS") "include"))

(define all
  (filter (lambda (entry)
            (or include-drafts?
              (not (string=? "true" (assoc-ref entry 'draft)))))
          (map doc (org-paths))))

(define (entry-seconds entry)
  (let ((date (assoc-ref entry 'date)))
    (if (string-null? date)
      0
      (time-second
       (date->time-utc
        (string->date (string-append date "T12:00:00")
                      "~Y-~m-~dT~H:~M:~S"))))))

(define posts
  (sort (filter (lambda (entry) (post-path? (assoc-ref entry 'path))) all)
        (lambda (a b) (> (entry-seconds a) (entry-seconds b)))))

;;; ---------------------------------------------------------------- text of HTML

(define (read-public rel)
  (let ((path (string-append public "/" rel)))
    (if (file-exists? path) (read-file path) "")))

(define (remove-delimited text open close)
  "Remove every OPEN ... CLOSE block, replacing it with a space."
  (let loop ((start 0) (parts '()))
    (let ((hit (string-contains text open start)))
      (if hit
        (let ((end (string-contains text close (+ hit (string-length open)))))
          (if end
            (loop (+ end (string-length close))
                  (cons " "
                        (cons (substring text start hit) parts)))
            (string-concatenate
             (reverse (cons (substring text start) parts)))))
        (string-concatenate
         (reverse (cons (substring text start) parts)))))))

(define (element-rx tag)
  (make-regexp (string-append "<" tag "([ \t\r\n][^>]*)?>")
               regexp/icase))

(define (close-rx tag)
  (make-regexp (string-append "</" tag "[ \t\r\n]*>") regexp/icase))

(define (remove-element text tag)
  "Remove every TAG element, as the script/style/template pass did."
  (let ((open (element-rx tag))
        (close (close-rx tag)))
    (let loop ((start 0) (parts '()))
      (let ((match (regexp-exec open text start)))
        (if match
          (let ((end (regexp-exec close text (match:end match 0))))
            (if end
              (loop (match:end end 0)
                    (cons " "
                          (cons (substring text start (match:start match 0))
                                parts)))
              (string-concatenate
               (reverse (cons (substring text start) parts)))))
          (string-concatenate
           (reverse (cons (substring text start) parts))))))))

(define (nav-end text class hit)
  "End of the NAV starting at HIT when it carries CLASS, otherwise #f."
  (let ((len (string-length text))
        (after (+ hit 4)))
    (and (< after len)
      (or (char=? (string-ref text after) #\>)
        (char-whitespace? (string-ref text after)))
      (let ((gt (string-index text #\> after)))
        (and gt
          (string-contains
           (string-downcase (substring text hit (+ gt 1)))
           class)
          (let ((close (string-contains-ci text "</nav" (+ gt 1))))
            (and close (string-index text #\> close))))))))

(define (remove-nav-class text class)
  "Remove `<nav ... class=CLASS ...> ... </nav>`, as the regexes did."
  (define (ranges search found)
    (let ((hit (string-contains-ci text "<nav" search)))
      (if hit
        (let ((end (nav-end text class hit)))
          (if end
            (ranges end (cons (cons hit (+ end 1)) found))
            (ranges (+ hit 1) found)))
        (reverse found))))
  (define (remove start remaining parts)
    (if (null? remaining)
      (string-concatenate
       (reverse (cons (substring text start) parts)))
      (let ((range (car remaining)))
        (remove (cdr range) (cdr remaining)
                (cons " " (cons (substring text start (car range))
                                parts))))))
  (remove 0 (ranges 0 (quote ())) (quote ())))

(define (remove-literal-block text open close)
  (let loop ((start 0) (parts '()))
    (let ((hit (string-contains text open start)))
      (if hit
        (let ((end (string-contains text close (+ hit (string-length open)))))
          (if end
            (loop (+ end (string-length close))
                  (cons " " (cons (substring text start hit) parts)))
            (string-concatenate
             (reverse (cons (substring text start) parts)))))
        (string-concatenate
         (reverse (cons (substring text start) parts)))))))

(define (main-content html)
  (let ((hit (string-contains-ci html "<main")))
    (if (and hit
          (< (+ hit 5) (string-length html))
          (or (char=? (string-ref html (+ hit 5)) #\>)
            (char-whitespace? (string-ref html (+ hit 5)))))
      (let ((start (string-index html #\> hit)))
        (if start
          (let ((close (string-contains-ci html "</main" (+ start 1))))
            (if close (substring html (+ start 1) close) ""))
          ""))
      "")))

(define entities
  '(("amp" . "&") ("lt" . "<") ("gt" . ">") ("quot" . "\"")
    ("apos" . "'") ("nbsp" . " ") ("laquo" . "«") ("raquo" . "»")
    ("hellip" . "…") ("mdash" . "—") ("ndash" . "–")
    ("lsquo" . "‘") ("rsquo" . "’") ("ldquo" . "“")
    ("rdquo" . "”") ("times" . "×") ("middot" . "·")
    ("bull" . "•") ("rarr" . "→") ("larr" . "←") ("deg" . "°")))

(define entity-rx
  (make-regexp "&(#\\d+|#x[0-9a-f]+|[a-z][a-z0-9]*);" regexp/icase))

(define (entity-value body match)
  (if (string-prefix? "#" body)
    (let* ((hex? (and (> (string-length body) 1)
                   (memv (string-ref body 1) '(#\x #\X))))
           (digits (substring body (if hex? 2 1)))
           (code (string->number digits (if hex? 16 10))))
      (if (and code (<= 0 code #x10ffff))
        (string (integer->char code))
        match))
    (or (assoc-ref entities (string-downcase body)) match)))

(define (decode-entities text)
  (let loop ((start 0) (parts '()))
    (let ((match (regexp-exec entity-rx text start)))
      (if match
        (loop (match:end match 0)
              (cons (entity-value (match:substring match 1)
                                  (match:substring match 0))
                    (cons (substring text start (match:start match 0))
                          parts)))
        (string-concatenate
         (reverse (cons (substring text start) parts)))))))

(define (strip-tags text)
  "Replace every `<...>` with a space, like the regex `<[^>]*>` did."
  (let ((len (string-length text)))
    (let loop ((i 0) (start 0) (parts '()))
      (if (>= i len)
        (string-concatenate
         (reverse (cons (substring text start) parts)))
        (if (char=? (string-ref text i) #\<)
          (let ((end (string-index text #\> i)))
            (if end
              (loop (+ end 1) (+ end 1)
                    (cons " " (cons (substring text start i) parts)))
              (string-concatenate
               (reverse (cons (substring text start) parts)))))
          (loop (+ i 1) start parts))))))

(define (collapse-space text)
  (let ((len (string-length text)))
    (define (skip i)
      (if (and (< i len) (char-whitespace? (string-ref text i)))
        (skip (+ i 1))
        i))
    (let loop ((i 0) (start 0) (parts '()))
      (if (>= i len)
        (string-trim-both
         (string-concatenate (reverse (cons (substring text start) parts))))
        (if (char-whitespace? (string-ref text i))
          (let ((next (skip (+ i 1))))
            (loop next next
                  (cons " " (cons (substring text start i) parts))))
          (loop (+ i 1) start parts))))))

(define (text-of html)
  (let* ((main (main-content html))
         (c1 (remove-delimited main "<!--" "-->"))
         (c2 (remove-element c1 "script"))
         (c3 (remove-element c2 "style"))
         (c4 (remove-element c3 "template"))
         (c5 (remove-nav-class c4 "aria-label=\"breadcrumb\""))
         (c6 (remove-literal-block c5 "<p class=\"post-meta\">" "</p>"))
         (c7 (remove-literal-block c6
                                   "<div class=\"container\">Etiquetas:"
                                   "</div>"))
         (c8 (remove-nav-class c7 "class=\"table-of-contents\""))
         (plain (strip-tags c8))
         (decoded (decode-entities plain))
         (spaced (regexp-substitute/global #f "§" decoded (quote pre) " " (quote post))))
    (collapse-space spaced)))

(define (published-file url)
  (let ((clean (string-trim url #\/)))
    (cond
      [(string=? url "/") "index.html"]
      [(string-suffix? "/" url) (string-append clean "index.html")]
      [else clean])))

;;; ---------------------------------------------------------------------- JSON

(define (json-string value)
  (let ((len (string-length value)))
    (let loop ((i 0) (start 0) (parts '()))
      (if (>= i len)
        (string-append
         "\""
         (string-concatenate
          (reverse (cons (substring value start) parts)))
         "\"")
        (let ((c (string-ref value i)))
          (cond
            [(char=? c #\") (loop (+ i 1) (+ i 1)
                                  (cons "\\\"" (cons (substring value start i)
                                                     parts)))]
            [(char=? c #\\) (loop (+ i 1) (+ i 1)
                                  (cons "\\\\" (cons (substring value start i)
                                                     parts)))]
            [(char=? c #\newline) (loop (+ i 1) (+ i 1)
                                        (cons "\\n" (cons (substring value start i)
                                                          parts)))]
            [(char=? c #\return) (loop (+ i 1) (+ i 1)
                                       (cons "\\r" (cons (substring value start i)
                                                         parts)))]
            [(char=? c #\tab) (loop (+ i 1) (+ i 1)
                                    (cons "\\t" (cons (substring value start i)
                                                      parts)))]
            [(< (char->integer c) #x20)
             (loop (+ i 1) (+ i 1)
                   (cons (format #f "\\u~4,'0x" (char->integer c))
                         (cons (substring value start i) parts)))]
            [else (loop (+ i 1) start parts)]))))))

(define (json-object pairs) (list 'object pairs))
(define (json-array values) (list 'array values))

(define (json value)
  (cond
    [(and (pair? value) (eq? (car value) 'object))
     (format #f "{~a}"
             (string-join
              (map (lambda (pair)
                     (format #f "~a:~a"
                             (json-string (symbol->string (car pair)))
                             (json (cdr pair))))
                   (cadr value))
              ","))]
    [(and (pair? value) (eq? (car value) 'array))
     (format #f "[~a]" (string-join (map json (cadr value)) ","))]
    [(string? value) (json-string value)]
    [(number? value) (number->string value)]
    [(boolean? value) (if value "true" "false")]
    [else "null"]))

;;; --------------------------------------------------------------------- index

(define (group-ordered entries key)
  "Group in first-seen key order, keeping each group in entry order."
  (let ((groups '()))
    (for-each
     (lambda (entry)
       (for-each
        (lambda (k)
          (let ((hit (assoc k groups)))
            (if hit
              (set-cdr! hit (cons entry (cdr hit)))
              (set! groups (acons k (list entry) groups)))))
        (key entry)))
     entries)
    (map (lambda (group) (cons (car group) (reverse (cdr group))))
         (reverse groups))))

(define (tag-label group)
  (let* ((slug (car group))
         (first (cadr group)))
    (or (find (lambda (tag) (string=? (site-slug tag) slug)) (doc-tags first))
      slug)))

(define tags
  (group-ordered posts (lambda (entry) (map site-slug (doc-tags entry)))))

(define authors
  (group-ordered posts (lambda (entry) (list (site-slug (author-of entry))))))

(define (archive-entry url title description)
  (list (cons 'url url)
        (cons 'title title)
        (cons 'description description)
        (cons 'tags '())))

(define archive
  (append
   (list (archive-entry
          "/" "¡Bienvenid@!"
          (string-append
           "Portada de Urutaú Limited con acceso a publicaciones recientes "
           "y secciones principales del sitio."))
         (archive-entry
          "/posts/" "Archivo de publicación"
          (string-append
           "Archivo del blog de Urutaú Limited con todas las publicaciones "
           "ordenadas por fecha.")))
   (map (lambda (group)
          (archive-entry
           (string-append "/tags/" (car group) "/")
           (format #f "Posts etiquetados como ~a" (tag-label group))
           (format #f "Archivo de publicaciones etiquetadas como ~a."
                   (car group))))
        tags)
   (map (lambda (group)
          (archive-entry
           (string-append "/author/" (car group) "/")
           (format #f "Artículos escritos por: ~a" (author-of (cadr group)))
           (format #f "Archivo de publicaciones escritas por ~a."
                   (author-of (cadr group)))))
        authors)))

(define (description-only? entry)
  "Deno indexed these before publish.ts moved the flat file to its directory:
  standalone pages and wiki subpages. Posts and `index.org` pages were already
  at their canonical paths when the index ran."
  (let ((path (assoc-ref entry 'path)))
    (and path
      (not (member path '("content/404.org" "content/offline.org")))
      (not (string-prefix? "content/blog/articles/" path))
      (not (string=? (car (last-pair (string-split path #\/)))
                     "index.org")))))

(define (index-entry entry)
  (let* ((description (string-trim (assoc-ref entry 'description)))
         (text (if (description-only? entry)
                 ""
                 (text-of (read-public
                           (published-file (assoc-ref entry 'url))))))
         (tags (filter (lambda (tag) (not (string-null? tag)))
                       (map string-trim-both (doc-tags entry)))))
    (json-object
     (list (cons 'title (string-trim (assoc-ref entry 'title)))
           (cons 'url (assoc-ref entry 'url))
           (cons 'description description)
           (cons 'tags (json-array tags))
           (cons 'text (if (string-null? text) description text))))))

(define index
  (json-array (map index-entry (append all archive))))

(call-with-output-file out
                       (lambda (port) (display (json index) port)))

(format #t "search: ~a documents at ~a~%" (length all) out)
;;; search.scm ends here.
