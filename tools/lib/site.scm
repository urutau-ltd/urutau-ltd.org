;;; site.scm --- page chrome, metadata and HTML helpers for the SSG -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Shared by tools/guile-publish.scm and tools/guile-labels.scm.  The
;;; generated markup must match the old Deno publisher byte for byte; the
;;; comments call out the few places where JavaScript string rules matter.

(define-module (site)
  #:use-module (ice-9 format)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 textual-ports)
  #:use-module (nyc)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)
  #:use-module (srfi srfi-19)
  #:export (SITE public-dir content-dir default-description
            slurp-file write-public try-read-public
            org-files url-of doc docs post-path post-entry? is-post?
            by-date-desc group-by esc
            anchor-headings promote-headings fix-links label-tables
            inject-toc short-date format-date
            page bare-page wrap wrap-post published-path org-title
            feed link-list schema json-string
            replace-first string-replace-all))

(define SITE "https://urutau-ltd.org")
(define public-dir "public")
(define content-dir "content")
(define default-description "Una instalación perdida en tu oído")

;;; ------------------------------------------------------------------- strings

(define (char-space? c)
  (or (char-whitespace? c)
      (char=? c (integer->char #xa0))
      (char=? c (integer->char #x2028))
      (char=? c (integer->char #x2029))
      (char=? c (integer->char #xfeff))))

(define (js-trim value)
  "Trim whitespace like JavaScript's String.prototype.trim."
  (let* ((len (string-length value))
         (start (let loop ((i 0))
                  (if (and (< i len) (char-space? (string-ref value i)))
                      (loop (+ i 1))
                      i)))
         (end (let loop ((i len))
                (if (and (> i start) (char-space? (string-ref value (- i 1))))
                    (loop (- i 1))
                    i))))
    (substring value start end)))

(define (string-replace-all text from to)
  (if (string-null? from)
      text
      (let loop ((start 0) (parts '()))
        (let ((hit (string-contains text from start)))
          (if hit
              (loop (+ hit (string-length from))
                    (cons to (cons (substring text start hit) parts)))
              (string-concatenate
               (reverse (cons (substring text start) parts))))))))

(define (replace-first text from to)
  (let ((hit (string-contains text from)))
    (if hit
        (string-append (substring text 0 hit)
                       to
                       (substring text (+ hit (string-length from))))
        text)))

(define tag-rx (make-regexp "<[^>]+>"))

(define (strip-tags text)
  (let loop ((start 0) (parts '()))
    (let ((match (regexp-exec tag-rx text start)))
      (if match
          (loop (match:end match 0)
                (cons (substring text start (match:start match 0)) parts))
          (string-concatenate
           (reverse (cons (substring text start) parts)))))))

(define (esc value)
  (string-replace-all
   (string-replace-all
    (string-replace-all
     (string-replace-all value "&" "&amp;")
     "<" "&lt;")
    ">" "&gt;")
   "\"" "&quot;"))

(define (json-string value)
  (with-output-to-string
    (lambda ()
      (display "\"")
      (string-for-each
       (lambda (c)
         (let ((n (char->integer c)))
           (cond
             [(char=? c #\") (display "\\\"")]
             [(char=? c #\\) (display "\\\\")]
             [(char=? c #\newline) (display "\\n")]
             [(char=? c #\return) (display "\\r")]
             [(char=? c #\tab) (display "\\t")]
             [(< n #x20) (format #t "\\u~4,'0x" n)]
             [(char=? c #\<) (display "\\u003c")]
             [else (display c)])))
       value)
      (display "\""))))

;;; ----------------------------------------------------------------------- io

(define (slurp-file path)
  (call-with-input-file path get-string-all))

(define (ensure-dir path)
  (unless (file-exists? path)
    (let ((parent (dirname path)))
      (unless (string=? parent path)
        (ensure-dir parent)))
    (catch #t (lambda () (mkdir path)) (lambda _ #t))))

(define (write-public rel text)
  (let ((path (string-append public-dir "/" rel)))
    (ensure-dir (dirname path))
    (call-with-output-file path
      (lambda (port) (display text port)))))

(define (try-read-public rel)
  (let ((path (string-append public-dir "/" rel)))
    (catch #t
      (lambda () (slurp-file path))
      (lambda _ #f))))

(define (org-files)
  "Every .org under content/, relative to it, in readdir order."
  (define (walk rel)
    (let ((port (opendir (if (string-null? rel)
                             content-dir
                             (string-append content-dir "/" rel)))))
      (let loop ((acc '()))
        (let ((entry (readdir port)))
          (if (eof-object? entry)
              (begin (closedir port) (reverse acc))
              (if (member entry '("." ".."))
                  (loop acc)
                  (let* ((path (if (string-null? rel)
                                   entry
                                   (string-append rel "/" entry)))
                         (full (string-append content-dir "/" path)))
                    (if (eq? (stat:type (stat full)) 'directory)
                        (loop (append (reverse (walk path)) acc))
                        (if (string-suffix? ".org" entry)
                            (loop (cons path acc))
                            (loop acc))))))))))
  (walk ""))

(define (content-relative path)
  (if (string-prefix? "content/" path)
      (substring path (string-length "content/"))
      path))

(define (url-of path)
  (let ((p (content-relative path)))
    (cond
      [(string=? p "index.org") "/"]
      [(string=? p "404.org") "/404.html"]
      [(string=? p "offline.org") "/offline.html"]
      [(string-prefix? "blog/articles/" p)
       (let* ((rest (substring p (string-length "blog/articles/")))
              (slash (string-index rest #\/)))
         (if (and slash (string-suffix? ".org" rest))
             (let ((type (substring rest 0 slash))
                   (name (string-drop-right (substring rest (+ slash 1)) 4)))
               (string-append "/posts/" type "/" name "/"))
             (string-append "/" (string-drop-right p 4) "/")))]
      [else
       (let ((q (string-drop-right p 4)))
         (if (string-suffix? "/index" q)
             (string-append "/" (string-drop-right q 6) "/")
             (string-append "/" q "/")))])))

(define (field keys key)
  (or (keyword-ref keys key) ""))

(define (split-tags raw)
  (let ((parts (string-split raw #\,)))
    (filter (lambda (value) (not (string-null? value)))
            (map js-trim parts))))

(define (doc path)
  (let* ((rel (content-relative path))
         (full (string-append content-dir "/" rel))
         (text (slurp-file full))
         (keys (parse-keywords text))
         (reading-words (string->number (field keys "reading_words")))
         (reading-minutes (string->number (field keys "reading_minutes"))))
    (list (cons 'org (string-append "content/" rel))
          (cons 'url (url-of rel))
          (cons 'title (field keys "title"))
          (cons 'description (field keys "description"))
          (cons 'date (field keys "date"))
          (cons 'author (let ((author (field keys "author")))
                          (if (string-null? author) default-author author)))
          (cons 'tags (split-tags (field keys "keywords")))
          (cons 'sample (field keys "sample"))
          (cons 'image (field keys "image"))
          (cons 'draft (string=? "true" (string-downcase (field keys "draft"))))
          (cons 'reading-words (or reading-words 0))
          (cons 'reading-minutes (or reading-minutes 0)))))

(define (docs)
  (map doc (org-files)))

(define (post-path entry)
  "Return (values type name) for a post URL, or #f values otherwise."
  (let ((url (assoc-ref entry 'url)))
    (if (and url
             (string-prefix? "/posts/" url)
             (string-suffix? "/" url))
        (let* ((rest (substring url 7 (- (string-length url) 1)))
               (slash (string-index rest #\/)))
          (if slash
              (let ((type (substring rest 0 slash))
                    (name (substring rest (+ slash 1))))
                (if (and (not (string-null? type))
                         (not (string-null? name))
                         (not (string-contains name "/")))
                    (values type name)
                    (values #f #f)))
              (values #f #f)))
        (values #f #f))))

(define (post-entry? entry)
  (call-with-values (lambda () (post-path entry))
    (lambda (type name) (and type name #t))))

(define (is-post? entry) (post-entry? entry))

(define (by-date-desc a b)
  (let ((da (assoc-ref a 'date))
        (db (assoc-ref b 'date)))
    (string>? (or da "") (or db ""))))

(define (group-by entries key)
  "Group entries by key in first-seen key order; each group keeps input order."
  (let ((groups '()))
    (for-each
     (lambda (entry)
       (for-each
        (lambda (k)
          (let ((hit (assoc k groups)))
            (if hit
                (set-cdr! hit (append (cdr hit) (list entry)))
                (set! groups (append groups (list (cons k (list entry))))))))
        (key entry)))
     entries)
    groups))

(define (org-title rel)
  (let* ((full (string-append content-dir "/" rel))
         (keys (parse-keywords (slurp-file full)))
         (title (field keys "title")))
    (if (string-null? title)
        (if (string-suffix? ".org" rel)
            (string-drop-right rel 4)
            rel)
        title)))

(define (published-path entry)
  (let ((org (content-relative (assoc-ref entry 'org))))
    (string-append
     (if (string-suffix? ".org" org) (string-drop-right org 4) org)
     ".html")))

;;; ------------------------------------------------------------- HTML scanning

(define (digit-value c)
  (and (char>=? c #\0) (char<=? c #\9)
       (- (char->integer c) (char->integer #\0))))

(define (hex-byte b)
  (let ((hex "0123456789ABCDEF"))
    (string (string-ref hex (quotient b 16))
            (string-ref hex (remainder b 16)))))

(define (utf8-bytes c)
  (let ((n (char->integer c)))
    (cond
      [(< n #x80) (list n)]
      [(< n #x800)
       (list (logior #xC0 (ash n -6))
             (logior #x80 (logand n #x3F)))]
      [(< n #x10000)
       (list (logior #xE0 (ash n -12))
             (logior #x80 (logand (ash n -6) #x3F))
             (logior #x80 (logand n #x3F)))]
      [else
       (list (logior #xF0 (ash n -18))
             (logior #x80 (logand (ash n -12) #x3F))
             (logior #x80 (logand (ash n -6) #x3F))
             (logior #x80 (logand n #x3F)))])))

(define (uri-unreserved? c)
  (or (and (char>=? c #\a) (char<=? c #\z))
      (and (char>=? c #\A) (char<=? c #\Z))
      (and (char>=? c #\0) (char<=? c #\9))
      (memv c (list #\- #\_ #\. #\! #\~ #\* #\' #\( #\)))))

(define (encode-uri-component value)
  (with-output-to-string
    (lambda ()
      (string-for-each
       (lambda (c)
         (if (uri-unreserved? c)
             (display c)
             (for-each (lambda (b)
                         (display "%")
                         (display (hex-byte b)))
                       (utf8-bytes c))))
       value))))

(define (collapse-whitespace-hyphen value)
  (let loop ((chars (string->list value)) (out '()) (prev-space #f))
    (cond
      [(null? chars) (list->string (reverse out))]
      [(char-space? (car chars))
       (if prev-space
           (loop (cdr chars) out #t)
           (loop (cdr chars) (cons #\- out) #t))]
      [else (loop (cdr chars) (cons (car chars) out) #f)])))

(define (find-close-heading html level start)
  (let ((close (string-append "</h" (number->string level) ">")))
    (string-contains html close start)))

(define (heading-close-length level)
  (+ 4 (string-length (number->string level))))

(define (anchor-headings html . rest)
  (let ((from (if (pair? rest) (car rest) 1)))
    (let loop ((search 0) (last 0) (parts '()))
      (let ((lt (string-contains html "<h" search)))
        (if (not lt)
            (string-concatenate
             (reverse (cons (substring html last) parts)))
            (let* ((level (and (< (+ lt 2) (string-length html))
                               (digit-value (string-ref html (+ lt 2)))))
                   (gt (and level (string-contains html ">" (+ lt 2)))))
              (if (and level (>= level from) (<= level 6) gt)
                  (let ((close-start (find-close-heading html level (+ gt 1))))
                    (if close-start
                        (let* ((close-end (+ close-start
                                             (heading-close-length level)))
                               (inner (substring html (+ gt 1) close-start))
                               (text (js-trim inner))
                               (plain (js-trim (strip-tags text)))
                               (id (encode-uri-component
                                    (collapse-whitespace-hyphen
                                     (string-downcase plain))))
                               (tag (string-append
                                     "<h" (number->string level)
                                     " id=\"" id "\" tabindex=\"-1\"><a class=\"text-decoration-none\" href=\"#"
                                     id "\">§</a> " text "</h"
                                     (number->string level) ">")))
                          (loop close-end close-end
                                (cons tag (cons (substring html last lt)
                                                parts))))
                        (loop (+ lt 2) last parts)))
                  (loop (+ lt 2) last parts))))))))

(define (promote-headings html)
  (let ((rx (make-regexp "<h([2-6])([^>]*)>")))
    (let loop ((start 0) (last 0) (promoted #f) (parts '()))
      (let ((match (regexp-exec rx html start)))
        (if (not match)
            (string-concatenate
             (reverse (cons (substring html last) parts)))
            (let* ((level (string->number (match:substring match 1)))
                   (attrs (match:substring match 2))
                   (gt (match:end match 0))
                   (close (string-append "</h" (number->string level) ">"))
                   (close-start (string-contains html close gt)))
              (if (not close-start)
                  (loop gt last promoted parts)
                  (let* ((close-end (+ close-start (string-length close)))
                         (inner (substring html gt close-start))
                         (prefix (substring html last (match:start match 0))))
                    (if promoted
                        (loop close-end close-end promoted
                              (cons (substring html (match:start match 0)
                                               close-end)
                                    (cons prefix parts)))
                        (let* ((new-level (number->string (- level 1)))
                               (tag (string-append "<h" new-level attrs ">"
                                                   inner "</h" new-level ">")))
                          (loop close-end close-end #t
                                (cons tag (cons prefix parts)))))))))))))

(define (fix-links html)
  (string-replace-all
   (string-replace-all
    (string-replace-all html "href=\"file:///" "href=\"/")
    "src=\"file:///" "src=\"/")
   "&hellip;" "..."))

(define (heading-positions html)
  "Collect (<pos> . <text>) for every h1..h6 tag pair in HTML."
  (let loop ((start 0) (acc '()))
    (let ((lt (string-contains html "<h" start)))
      (if (not lt)
          (reverse acc)
          (let* ((level (and (< (+ lt 2) (string-length html))
                             (digit-value (string-ref html (+ lt 2)))))
                 (gt (and level (>= level 1) (<= level 6)
                          (string-contains html ">" (+ lt 2)))))
            (if (not gt)
                (loop (+ lt 2) acc)
                (let ((close-start (find-close-heading html level (+ gt 1))))
                  (if (not close-start)
                      (loop (+ lt 2) acc)
                      (let* ((close-end (+ close-start
                                           (heading-close-length level)))
                             (inner (substring html (+ gt 1) close-start))
                             (text (strip-tags inner))
                             (plain (if (string-prefix? "§" text)
                                        (let ((rest (substring text 1)))
                                          (let loop ((i 0))
                                            (if (and (< i (string-length rest))
                                                     (char-space? (string-ref rest i)))
                                                (loop (+ i 1))
                                                (substring rest i))))
                                        text))
                             (label (js-trim plain)))
                        (loop close-end (cons (cons lt label) acc)))))))))))

(define (label-tables html)
  (let* ((headings (heading-positions html))
         (table-prefix "<table"))
    (let loop ((start 0) (last 0) (parts '()))
      (let ((lt (string-contains html table-prefix start)))
        (if (not lt)
            (string-concatenate
             (reverse (cons (substring html last) parts)))
            (let* ((after (+ lt (string-length table-prefix)))
                   (boundary (and (< after (string-length html))
                                  (string-ref html after)))
                   (valid-boundary? (or (not boundary)
                                        (not (or (char-alphabetic? boundary)
                                                 (char-numeric? boundary)
                                                 (char=? boundary #\_)))))
                   (gt (and valid-boundary?
                            (string-contains html ">" after))))
              (if (not gt)
                  (loop (+ lt (string-length table-prefix)) last parts)
                  (let* ((match (substring html lt (+ gt 1)))
                         (attrs (substring html after gt))
                         (replacement
                          (if (string-contains match "aria-label=")
                              match
                              (let ((before (filter (lambda (h) (< (car h) lt))
                                                    headings)))
                                (let ((label (if (pair? before)
                                                 (cdr (car (last-pair before)))
                                                 "Tabla")))
                                  (string-append "<table aria-label=\""
                                                 (esc label) "\""
                                                 attrs ">"))))))
                    (loop (+ gt 1) (+ gt 1)
                          (cons replacement (cons (substring html last lt) parts)))))))))))

(define (toc-heading-matches html)
  (let loop ((start 0) (acc '()))
    (let ((lt (string-contains html "<h" start)))
      (if (not lt)
          (reverse acc)
          (let* ((level (and (< (+ lt 2) (string-length html))
                             (digit-value (string-ref html (+ lt 2)))))
                 (gt (and level (>= level 2) (<= level 6)
                          (string-contains html ">" (+ lt 2)))))
            (if (not gt)
                (loop (+ lt 2) acc)
                (let* ((attrs (substring html (+ lt 2) gt))
                       (id-at (string-contains attrs "id=\"")))
                  (if (not id-at)
                      (loop (+ lt 2) acc)
                      (let* ((id-start (+ id-at 4))
                             (id (if (< id-start (string-length attrs))
                                     (let ((quote (string-index attrs #\" id-start)))
                                       (and quote (substring attrs id-start quote)))
                                     #f)))
                        (if (not id)
                            (loop (+ lt 2) acc)
                            (let ((close-start (find-close-heading html level (+ gt 1))))
                              (if (not close-start)
                                  (loop (+ lt 2) acc)
                                  (let* ((close-end (+ close-start
                                                       (heading-close-length
                                                        level)))
                                         (inner (substring html (+ gt 1) close-start))
                                         (text (strip-tags inner))
                                         (rest (if (and (> (string-length text) 0)
                                                        (char=? (string-ref text 0) #\§))
                                                   (substring text 1)
                                                   text))
                                         (trimmed (let loop ((i 0))
                                                    (if (and (< i (string-length rest))
                                                             (char-space? (string-ref rest i)))
                                                        (loop (+ i 1))
                                                        (substring rest i))))
                                         (label (js-trim trimmed)))
                                    (loop close-end
                                          (cons (list level id label) acc)))))))))))))))

(define (inject-toc html)
  (if (not (string-contains html "<!--TOC-->"))
      html
      (let ((headings (toc-heading-matches html)))
        (if (null? headings)
            (replace-first html "<!--TOC-->" "")
            (let loop ((rest headings) (open '()) (out ""))
              (if (null? rest)
                  (let cleanup ((open open) (out out))
                    (if (null? open)
                        (replace-first
                         html "<!--TOC-->"
                         (string-append "<nav class=\"table-of-contents\">"
                                        out "</nav>"))
                        (cleanup (cdr open) (string-append out "</li></ul>"))))
                  (let* ((heading (car rest))
                         (level (car heading))
                         (id (cadr heading))
                         (label (caddr heading)))
                    (let close ((open open) (out out))
                      (if (and (pair? open) (< level (car open)))
                          (close (cdr open) (string-append out "</li></ul>"))
                          (if (and (pair? open) (= level (car open)))
                              (loop (cdr rest) open
                                    (string-append out "</li><li><a href=\"#"
                                                   id "\">" label "</a>"))
                              (loop (cdr rest) (cons level open)
                                    (string-append
                                     out "<ul class=\"nested-list\"><li><a href=\"#"
                                     id "\">" label "</a>"))))))))))))

;;; ----------------------------------------------------------------- dates

(define weekdays-short
  #("dom" "lun" "mar" "mié" "jue" "vie" "sáb"))
(define months-long
  #("enero" "febrero" "marzo" "abril" "mayo" "junio"
    "julio" "agosto" "septiembre" "octubre" "noviembre" "diciembre"))
(define months-short
  #("ene" "feb" "mar" "abr" "may" "jun"
    "jul" "ago" "sept" "oct" "nov" "dic"))

(define (parse-y-m-d date)
  (let ((match (regexp-exec (make-regexp "^([0-9]{4})-([0-9]{2})-([0-9]{2})$")
                            date)))
    (and match
         (list (string->number (match:substring match 1))
               (string->number (match:substring match 2))
               (string->number (match:substring match 3))))))

(define (date-weekday y m d)
  (let* ((moment (string->date (format #f "~a-~2,'0d-~2,'0dT12:00:00" y m d)
                               "~Y-~m-~dT~H:~M:~S")))
    (date-week-day moment)))

(define (format-date date)
  (let ((parts (parse-y-m-d date)))
    (if (not parts)
        date
        (let* ((y (car parts)) (m (cadr parts)) (d (caddr parts)))
          (format #f "~a de ~a de ~a"
                  d (vector-ref months-long (- m 1)) y)))))

(define (short-date date)
  (let ((parts (parse-y-m-d date)))
    (if (not parts)
        date
        (let* ((y (car parts)) (m (cadr parts)) (d (caddr parts))
               (wd (date-weekday y m d)))
          (format #f "~a, ~a de ~a de ~a"
                  (vector-ref weekdays-short wd)
                  d
                  (vector-ref months-short (- m 1))
                  y)))))

;;; --------------------------------------------------------------- metadata

(define (meta-get meta key default)
  (let ((hit (assoc key meta)))
    (if hit (cdr hit) default)))

(define (absolute-url value)
  (if (or (string-prefix? "http://" value)
          (string-prefix? "https://" value))
      value
      (string-append SITE
                     (if (string-prefix? "/" value)
                         value
                         (string-append "/" value)))))

(define (og-image url)
  (if (or (string=? url "/posts/")
          (let* ((prefix "/posts/")
                 (len (string-length prefix)))
            (and (string-prefix? prefix url)
                 (string-suffix? "/" url)
                 (let* ((rest (substring url len (- (string-length url) 1)))
                        (slash (string-index rest #\/)))
                   (and slash
                        (not (string-contains (substring rest (+ slash 1)) "/"))
                        (not (string-null? (substring rest 0 slash)))
                        (not (string-null? (substring rest (+ slash 1)))))))))
      (string-append SITE url "index.png")
      (string-append SITE "/img/urutau-ltd-og.png")))

(define HEAD
  "<script src=\"/js/theme-init.js\"></script><meta name=\"viewport\" content=\"width=device-width, initial-scale=1, shrink-to-fit=no\"><meta name=\"referrer\" content=\"no-referrer\"><meta name=\"author\" content=\"FuncProgLinux\"><meta name=\"theme-color\" content=\"#A5D8FF\"><meta name=\"application-name\" content=\"Urutaú Limited\"><link rel=\"stylesheet\" href=\"/assets/site.css\"><script type=\"module\" src=\"/assets/site.js\"></script><script defer src=\"/js/register-sw.js\"></script><script defer src=\"/js/contact-reveal.js\"></script><link rel=\"jslicense\" href=\"/jslicense/\"><link rel=\"icon\" sizes=\"32x32\" href=\"/favicon.ico\"><link rel=\"apple-touch-icon\" sizes=\"180x180\" href=\"/apple-touch-icon.png\"><link rel=\"icon\" sizes=\"any\" href=\"/img/favicon.svg\" type=\"image/svg+xml\"><link rel=\"manifest\" href=\"/manifest.json\">")

(define (metas title description url type)
  (let* ((desc (if (string-null? description) default-description description))
         (image (og-image url))
         (etitle (esc title))
         (edesc (esc desc)))
    (string-append
     "<title>" etitle "</title><meta name=\"title\" content=\"" etitle
     "\"><meta name=\"robots\" content=\"index, follow\"><meta name=\"language\" content=\"Spanish\"><meta name=\"description\" content=\""
     edesc "\"><meta property=\"og:type\" content=\"" type
     "\"><meta property=\"og:locale\" content=\"es\"><meta property=\"og:site_name\" content=\"Urutaú Limited\"><meta property=\"og:title\" content=\""
     etitle "\"><meta property=\"og:description\" content=\"" edesc
     "\"><meta property=\"og:url\" content=\"" SITE url
     "\"><link rel=\"canonical\" href=\"" SITE url
     "\"><meta property=\"og:image\" content=\"" image
     "\"><meta property=\"og:image:width\" content=\"1200\"><meta property=\"og:image:height\" content=\"600\"><meta property=\"og:image:type\" content=\"image/png\"><meta name=\"twitter:card\" content=\"summary_large_image\"><meta name=\"twitter:image\" content=\""
     image "\">")))

(define ORG_AUTHOR
  (string-append "{\"@type\":\"Organization\",\"name\":\"Urutaú Limited\",\"url\":\""
                 SITE "/\"}"))

(define (schema title description meta)
  (let* ((kind (meta-get meta 'kind "website"))
         (object
          (cond
            [(string=? kind "post")
             (let* ((image (absolute-url
                            (let ((img (meta-get meta 'image "")))
                              (if (string-null? img) "/posts/index.png" img))))
                    (date (meta-get meta 'date ""))
                    (date-ok (and (not (string-null? date))
                                  (parse-y-m-d date)
                                  #t))
                    (author (meta-get meta 'author default-author)))
               (string-append
                "{\"@context\":\"https://schema.org\",\"@type\":\"BlogPosting\",\"headline\":"
                (json-string title)
                ",\"description\":" (json-string description)
                ",\"image\":" (json-string image)
                (if date-ok
                    (string-append ",\"datePublished\":"
                                   (json-string
                                    (string-append date "T00:00:00.000Z")))
                    "")
                ",\"inLanguage\":\"es\",\"author\":{\"@type\":\"Person\",\"name\":"
                (json-string author) "}}"))]
            [(string=? kind "wiki")
             (string-append
              "{\"@context\":\"https://schema.org\",\"@type\":\"TechArticle\",\"headline\":"
              (json-string title)
              ",\"description\":" (json-string description)
              ",\"inLanguage\":\"es\",\"author\":" ORG_AUTHOR "}")]
            [else
             (string-append
              "{\"@context\":\"https://schema.org\",\"@type\":\"WebSite\",\"name\":\"Urutaú Limited\",\"url\":\""
              SITE "/\",\"description\":"
              (json-string (if (string-null? description)
                               default-description
                               description))
              ",\"inLanguage\":\"es\",\"author\":" ORG_AUTHOR "}")])))
    (string-append "<script type=\"application/ld+json\">" object
                   "</script>")))

(define (head title description url meta type)
  (string-append HEAD
                 (metas title description url (or type "website"))
                 (schema title description meta)))

;;; ------------------------------------------------------------------- chrome

(define (is-active? current target)
  (if (string=? target "/")
      (string=? current "/")
      (or (string=? current target)
          (string-prefix? (string-append target "/") current))))

(define (nav-item current href text)
  (let* ((on (is-active? current href))
         (link (string-append
                "<a href=\"" href "\" class=\""
                (if on "<button>" "")
                "\""
                (if on " aria-current=\"page\"" "")
                ">" text "</a>")))
    (if on
        (string-append "<li><strong>" link "</strong></li>")
        (string-append "<li>" link "</li>"))))

(define EXTERNAL
  "<li><strong><a href=\"https://forge.urutau-ltd.org/\" class=\"<button> inline-size:100%\" target=\"_blank\" rel=\"noopener noreferrer\">IT-Tools<v-h>(Abrir en una pestaña nueva)</v-h> ↗︎</a></strong></li><li><strong><a href=\"https://tool.urutau-ltd.org/\" class=\"<button> inline-size:100%\" target=\"_blank\" rel=\"noopener noreferrer\">CyberChef<v-h>(Abrir en una pestaña nueva)</v-h> ↗︎</a></strong></li><li><strong><a href=\"https://siren.urutau-ltd.org/\" class=\"<button> inline-size:100%\" target=\"_blank\" rel=\"noopener noreferrer\">Mermaid Editor<v-h>(Abrir en una pestaña nueva)</v-h> ↗︎</a></strong></li>")

(define (nav current)
  (string-append
   "<div class=\"sidebar-layout\"><header><img class=\"urutau-logo\" alt=\"Logitipo de Urutaú Limited mostrando una caricatura de un ave Nyctibius\" src=\"/img/urutau.png\" fetchpriority=\"high\"><p class=\"<h2>\"><strong>Urutaú Limited</strong></p><nav aria-label=\"Principal\"><ul role=\"list\" class=\"list-of-links\"><li></li>"
   (nav-item current "/" "Inicio")
   "<li></li>"
   (nav-item current "/posts/" "Blog")
   "<li><p><b>Organización</b></p><ul role=\"list\" class=\"margin\"><li></li>"
   (nav-item current "/about/" "Nosotros")
   "<li></li>"
   (nav-item current "/contact/" "Contacto")
   "<li></li>"
   (nav-item current "/recommends/" "Recomendados")
   "<li></li>"
   (nav-item current "/wiki/" "Wiki")
   "<li></li>"
   (nav-item current "/software/" "Software")
   "</ul></li><li><p><b>Legal</b></p><ul role=\"list\" class=\"margin list-of-links\"><li></li>"
   (nav-item current "/privacy-policy/" "Política de Privacidad")
   "<li></li>"
   (nav-item current "/libre-licenses/" "Licencias de código libre")
   "<li></li>"
   (nav-item current "/llm-policy/" "Política de uso de LLM's")
   "</ul></li>" EXTERNAL "</ul></nav></header><div><main style=\"--line-length: 60rem\">"))

(define NAVBAR
  "<header class=\"navbar\"><nav aria-label=\"Navegación\"><ul role=\"list\"><li><a href=\"/\">← Regresar al inicio</a></li></ul></nav></header>")

(define (copyright-years)
  (format #f "2025 - ~a" (date-year (current-date))))

(define (footer-inner)
  (string-append
   "<footer>\n"
   "<p><small>© " (copyright-years) " Urutaú Limited. (Casi) todos los derechos reservados. <chip>v2.2.0-rain-dances</chip></small> <button class=\"<button>\" type=\"button\" id=\"theme-toggle\" aria-label=\"Cambiar al tema oscuro\" aria-pressed=\"false\">🌓</button></p>\n"
   "<p>Suscribirse via: <a href=\"/posts.rss\">RSS 🔔</a> <a href=\"/posts.json\">JSON 📣</a></p>\n"
   "<p>Excepto donde se indique lo contrario, el trabajo escrito, publicaciones, opiniones y parte del contenio visual se encuentran bajo la licencia <a href=\"https://creativecommons.org/licenses/by-nd/4.0/deed.es\" target=\"_blank\" rel=\"noopener noreferrer\">Creative Commons Atribución/Reconocimiento-SinDerivados 4.0 Internacional (CC-BY-ND 4.0)</a>.<br><br>El <a href=\"https://sl.urutau-ltd.org/urutau-ltd/urutau-ltd.org\" target=\"_blank\" rel=\"noopener noreferrer\">código fuente</a> de este sitio web se encuentra bajo la licencia &nbsp; <a href=\"https://spdx.org/licenses/AGPL-3.0-or-later.html\" target=\"_blank\" rel=\"noopener noreferrer\">GNU Affero General Public License v3.0</a>&nbsp; o a tu elección, cualquier versión posterior de la misma licencia.</p>\n"
   "<p>Este sitio es compatible con LibreJS</p>\n"
   "<p>Hecho con <span class=\"heart-emoji\">🧉</span> en <a href=\"https://gnu.org/software/emacs\" target=\"_blank\" rel=\"noopener noreferrer\">GNU Emacs</a>, <a href=\"https://guix.gnu.org\" target=\"_blank\" rel=\"noopener noreferrer\">GNU Guix</a> y <a href=\"https://missing.style\" target=\"_blank\" rel=\"noopener noreferrer\">missing.css</a>.<br></p>\n"
   "</footer>"))

(define (page title description url body . rest)
  (let ((meta (if (pair? rest) (car rest) '())))
    (string-append
     "<!DOCTYPE html><html lang=\"es\"><head><meta charset=\"utf-8\">"
     (head title description url meta #f)
     "</head><body>"
     (nav url)
     body
     "</main>"
     (footer-inner)
     "</div></div></body></html>")))

(define (bare-page title description url body . rest)
  (let ((meta (if (pair? rest) (car rest) '())))
    (string-append
     "<!DOCTYPE html><html lang=\"es\"><head><meta charset=\"utf-8\">"
     (head title description url meta #f)
     "</head><body>"
     NAVBAR
     "<div class=\"container margin:auto\" style=\"--line-length: 60rem\"><div id=\"search\"></div></div><main style=\"--line-length: 60rem\">"
     body
     "</main>"
     (footer-inner)
     "</body></html>")))

(define (wrap html doc)
  (if (string-contains html "class=\"sidebar-layout\"")
      html
      (let* ((title (meta-get doc 'title ""))
             (description (meta-get doc 'description ""))
             (url (meta-get doc 'url ""))
             (type (meta-get doc 'type "website")))
        (replace-first
         (replace-first
          (replace-first html "</head>"
                        (string-append
                         (head title description url doc type)
                         "</head>"))
          "<body>"
          (string-append "<body>" (nav url)))
         "</body>"
         (string-append "</main>" (footer-inner)
                        "</div></div></body>")))))

(define (wrap-post html doc)
  (if (string-contains html "class=\"navbar\"")
      html
      (let* ((title (meta-get doc 'title ""))
             (description (meta-get doc 'description ""))
             (url (meta-get doc 'url ""))
             (type (meta-get doc 'type "website"))
             (meta (let loop ((rest doc) (acc '()))
                     (if (null? rest)
                         (cons (cons 'kind "post") acc)
                         (if (eq? (caar rest) 'type)
                             (loop (cdr rest) acc)
                             (loop (cdr rest) (cons (car rest) acc)))))))
        (replace-first
         (replace-first
          (replace-first html "</head>"
                        (string-append
                         (head title description url meta type)
                         "</head>"))
          "<body>"
          (string-append "<body>" NAVBAR
                         "<main style=\"--line-length: 50rem\"><article>"))
         "</body>"
         (string-append "</article></main>" (footer-inner) "</body>")))))

;;; ------------------------------------------------------------ cards & feeds

(define (card entry i)
  (let ((title (assoc-ref entry 'title))
        (url (assoc-ref entry 'url))
        (description (assoc-ref entry 'description))
        (date (assoc-ref entry 'date))
        (tags (assoc-ref entry 'tags)))
    (string-append
     "<article class=\"crowded box\" aria-labelledby=\"post-" (number->string i)
     "\"><h3 id=\"post-" (number->string i) "\"><a href=\"" url "\">"
     (esc title) "</a></h3>"
     (if (and date (not (string-null? date)))
         (string-append
          "<time datetime=\"" date "T00:00:00.000Z\">Publicado el: "
          (format-date date) "</time> ")
         "")
     "<div class=\"container margin\">"
     (string-join
      (map (lambda (tag)
             (string-append "<chip class=\"info\"><a href=\"/tags/"
                            (slugify tag) "/\">" (esc tag) "</a></chip>"))
           tags)
      " ")
     "</div><p class=\"bold\">" (esc description) "</p></article>")))

(define (feed title list . rest)
  (let ((note (if (pair? rest) (car rest) "")))
    (let loop ((items list) (i 0) (cards '()))
      (if (null? items)
          (string-append
           "<h1>" (esc title)
           "</h1><h2 id=\"feed-label\">El blog actual contiene: "
           (number->string (length list))
           " artículos disponibles</h2>" note
           "<section role=\"feed\" aria-labelledby=\"feed-label\" aria-busy=\"false\">"
           (string-concatenate (reverse cards)) "</section>")
          (loop (cdr items) (+ i 1)
                (cons (card (car items) i) cards))))))

(define (link-list title list)
  (string-append
   "<h1>" (esc title) "</h1><ul>"
   (string-join
    (map (lambda (entry)
           (string-append "<li><a href=\"" (assoc-ref entry 'url) "\">"
                          (esc (assoc-ref entry 'title)) "</a></li>"))
         list)
    "")
   "</ul>"))
;;; site.scm ends here.
