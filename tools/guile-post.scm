#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; guile-post.scm --- sitemap, feeds and search from the Org tree -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces tools/sitemap.ts, the feed writers in tools/publish.ts and
;;; tools/search.ts.  It reads the Org tree once and writes sitemap.xml,
;;; posts.rss, posts.json and search.json using only ice-9, SRFI and nyc.

(use-modules (ice-9 format)
             (ice-9 match)
             (ice-9 regex)
             (nyc)
             (search)
             (srfi srfi-1)
             (srfi srfi-13)
             (srfi srfi-19))

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define site "https://urutau-ltd.org")
(define out-dir "public")

(let loop ((args (cdr (command-line))))
  (match args
    [("--out-dir" path . rest)
     (set! out-dir path)
     (loop rest)]
    [() #t]
    [(flag . _)
     (format (current-error-port) "guile-post: unknown option ~a\n" flag)
     (exit 2)]))

(define sitemap-out (string-append out-dir "/sitemap.xml"))
(define rss-out (string-append out-dir "/posts.rss"))
(define json-out (string-append out-dir "/posts.json"))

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
   (time-utc->date (make-time time-utc 0 seconds) 0)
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
  (slugify value))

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

(define all
  (filter (lambda (entry)
            (or include-drafts?
              (not (string=? "true" (assoc-ref entry 'draft)))))
          (map doc (org-paths))))

(define (entry-date entry)
  (assoc-ref entry 'date))

(define (entry-seconds entry)
  "Local noon of the entry date, like `new Date(date + \"T12:00:00\")`."
  (let ((date (entry-date entry)))
    (if (string-null? date)
      0
      (time-second
       (date->time-utc
        (string->date (string-append date "T12:00:00")
                      "~Y-~m-~dT~H:~M:~S"))))))

;; Newest first; ties keep the Org tree order, as the stable sort in Deno did.
(define posts
  (sort (filter post-entry? all)
        (lambda (a b) (> (entry-seconds a) (entry-seconds b)))))

;;; ------------------------------------------------------------------- sitemap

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

(call-with-output-file sitemap-out
                       (lambda (port)
                         (display "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" port)
                         (display (string-append
                                   "<urlset"
                                   " xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\""
                                   " xmlns:xhtml=\"http://www.w3.org/1999/xhtml\">")
                                  port)
                         (for-each
                          (lambda (entry)
                            (format port "<url><loc>~a~a</loc><lastmod>~a</lastmod></url>"
                                    site (car entry) (cdr entry)))
                          ordered)
                         (display "</urlset>\n" port)))

(format #t "sitemap: ~a URLs at ~a~%" (length ordered) sitemap-out)

;;; --------------------------------------------------------------------- feeds

(define xml-escape
  (case-lambda
    [(value)
     (with-output-to-string
       (lambda ()
         (string-for-each
          (lambda (c)
            (display
             (cond [(char=? c #\&) "&amp;"]
                   [(char=? c #\<) "&lt;"]
                   [(char=? c #\>) "&gt;"]
                   [(char=? c #\") "&quot;"]
                   [else c])))
          value)))]))

(define (string-replace-all text from to)
  (let loop ((start 0) (parts '()))
    (let ((hit (string-contains text from start)))
      (if hit
        (loop (+ hit (string-length from))
              (cons to (cons (substring text start hit) parts)))
        (string-concatenate
         (reverse (cons (substring text start) parts)))))))

(define (drop-block text open close)
  "Remove the first OPEN … CLOSE block, as the Deno regexes did."
  (let ((start (string-contains text open)))
    (if start
      (let ((end (string-contains text close start)))
        (if end
          (string-append (substring text 0 start)
                         (substring text (+ end (string-length close))))
          text))
      text)))

(define (post-parts entry)
  (let* ((rel (substring (assoc-ref entry 'path)
                         (string-length "content/blog/articles/")))
         (slash (string-index rel #\/)))
    (values (substring rel 0 slash)
            (string-drop-right (substring rel (+ slash 1)) 4))))

(define (feed-body entry)
  "Article body as it ships on the page, minus metadata and tag chips."
  (call-with-values (lambda () (post-parts entry))
    (lambda (type name)
      (let* ((path (string-append out-dir "/posts/" type "/" name
                                  "/index.html"))
             (html (if (file-exists? path) (read-file path) ""))
             (open (string-contains html "<main")))
        (let* ((body
                (if open
                  (let ((gt (string-index html #\> open))
                        (end (string-contains html "</main>" open)))
                    (if (and gt end)
                      (substring html (+ gt 1) end)
                      ""))
                  "")))
          (drop-block
           (drop-block body "<p class=\"post-meta\">" "</p>")
           "<div class=\"container\">Etiquetas:" "</div>"))))))

(define days #("Sun" "Mon" "Tue" "Wed" "Thu" "Fri" "Sat"))
(define months #("Jan" "Feb" "Mar" "Apr" "May" "Jun"
                 "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))

(define (rfc-822 date)
  "HTTP/RSS date for DATE at local noon, as `toUTCString` printed it."
  (let* ((seconds (time-second
                   (date->time-utc
                    (string->date (string-append date "T12:00:00")
                                  "~Y-~m-~dT~H:~M:~S"))))
         (moment (time-utc->date (make-time time-utc 0 seconds) 0)))
    (format #f "~a, ~2,'0d ~a ~4,'0d ~2,'0d:~2,'0d:~2,'0d GMT"
            (vector-ref days (date-week-day moment))
            (date-day moment)
            (vector-ref months (- (date-month moment) 1))
            (date-year moment)
            (date-hour moment)
            (date-minute moment)
            (date-second moment))))

(define (now-rfc-822)
  (let ((moment (time-utc->date (current-time time-utc) 0)))
    (format #f "~a, ~2,'0d ~a ~4,'0d ~2,'0d:~2,'0d:~2,'0d GMT"
            (vector-ref days (date-week-day moment))
            (date-day moment)
            (vector-ref months (- (date-month moment) 1))
            (date-year moment)
            (date-hour moment)
            (date-minute moment)
            (date-second moment))))

(define (last-build-rfc-822)
  "Latest post date, or SOURCE_DATE_EPOCH when the builder pins one. Keeps
feed output reproducible across builds."
  (let ((epoch (getenv "SOURCE_DATE_EPOCH")))
    (cond
      [(and epoch (string->number epoch))
       (let ((moment (time-utc->date
                      (make-time time-utc 0 (string->number epoch)) 0)))
         (format #f "~a, ~2,'0d ~a ~4,'0d ~2,'0d:~2,'0d:~2,'0d GMT"
                 (vector-ref days (date-week-day moment))
                 (date-day moment)
                 (vector-ref months (- (date-month moment) 1))
                 (date-year moment)
                 (date-hour moment)
                 (date-minute moment)
                 (date-second moment)))]
      [(pair? posts) (rfc-822 (entry-date (car posts)))]
      [else "Thu, 01 Jan 1970 00:00:00 GMT"])))

(define (rss-item entry)
  (let* ((url (string-append site (url-of (assoc-ref entry 'path))))
         (date (entry-date entry))
         (body (string-replace-all
                (string-replace-all (feed-body entry)
                                    "href=\"#"
                                    (string-append "href=\"" url "#"))
                "src=\"/"
                (string-append "src=\"" site "/"))))
    (string-append
     "<item>\n"
     "      <title>" (xml-escape (assoc-ref entry 'title)) "</title>\n"
     "      <link>" url "</link>\n"
     "      <guid isPermaLink=\"false\">" url "</guid>\n"
     "      " (if (string-null? date)
                ""
                (string-append "<pubDate>" (rfc-822 date) "</pubDate>")) "\n"
     "      <content:encoded>\n"
     "        <![CDATA[" body "]]>\n"
     "      </content:encoded>\n"
     "    </item>")))

(define rss
  (string-append
   "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
   "<rss"
   " xmlns:content=\"http://purl.org/rss/1.0/modules/content/\""
   " xmlns:wfw=\"http://wellformedweb.org/CommentAPI/\""
   " xmlns:dc=\"http://purl.org/dc/elements/1.1/\""
   " xmlns:atom=\"http://www.w3.org/2005/Atom\""
   " xmlns:sy=\"http://purl.org/rss/1.0/modules/syndication/\""
   " xmlns:slash=\"http://purl.org/rss/1.0/modules/slash/\""
   " version=\"2.0\">\n"
   "  <channel>\n"
   "    <link>" site "/</link>\n"
   "    <atom:link href=\"" site "/posts.rss\" rel=\"self\" "
   "type=\"application/rss+xml\"/>\n"
   "    <lastBuildDate>" (last-build-rfc-822) "</lastBuildDate>\n"
   "    <language>es</language>\n"
   "    <generator>Emacs</generator>\n"
   "    <author>\n"
   "      <name>FuncProgLinux</name>\n"
   "    </author>"
   (string-join (map rss-item posts) "\n    ")
   "\n  </channel>\n"
   "</rss>"))

(call-with-output-file rss-out
                       (lambda (port) (display rss port)))

;;; ------------------------------------------------------------------ jsonfeed

(define (json-string value)
  (let ((port (open-output-string)))
    (string-for-each
     (lambda (c)
       (let ((code (char->integer c)))
         (cond
           [(char=? c #\") (display "\\\"" port)]
           [(char=? c #\\) (display "\\\\" port)]
           [(char=? c #\newline) (display "\\n" port)]
           [(char=? c #\return) (display "\\r" port)]
           [(char=? c #\tab) (display "\\t" port)]
           [(< code #x20) (format port "\\u~4,'0x" code)]
           [else (display c port)])))
     value)
    (string-append "\"" (get-output-string port) "\"")))

(define (json-array values)
  (string-append "["
                 (string-join (map json-string values) ",")
                 "]"))

(define (json-item entry)
  (let* ((url (string-append site (url-of (assoc-ref entry 'path))))
         (date (entry-date entry))
         (pairs
          (append
           (list (cons "id" (json-string url))
                 (cons "url" (json-string url))
                 (cons "title" (json-string (assoc-ref entry 'title)))
                 (cons "language" (json-string "es"))
                 (cons "content_html" (json-string (feed-body entry))))
           (if (string-null? date)
             '()
             (list (cons "date_published"
                         (json-string (string-append date
                                                     "T00:00:00.000Z")))))
           (list (cons "tags" (json-array (tags-of entry)))))))
    (string-append
     "{"
     (string-join
      (map (lambda (pair)
             (string-append (json-string (car pair)) ":" (cdr pair)))
           pairs)
      ",")
     "}")))

(define json
  (string-append
   "{\"version\":\"https://jsonfeed.org/version/1.1\""
   ",\"home_page_url\":" (json-string (string-append site "/"))
   ",\"feed_url\":" (json-string (string-append site "/posts.json"))
   ",\"language\":\"es\""
   ",\"authors\":[{\"name\":\"FuncProgLinux\"}]"
   ",\"items\":[" (string-join (map json-item posts) ",") "]}"))

(call-with-output-file json-out
                       (lambda (port) (display json port)))

(format #t "feeds: ~a posts at ~a and ~a~%" (length posts) rss-out json-out)

(define search-count (write-search all out-dir))
(format #t "search: ~a documents at ~a/search.json~%" search-count out-dir)

(define (write-well-known)
  "Write the trust.txt and gpc.json that v1's wellKnown plugin generated."
  (let ((dir (string-append out-dir "/.well-known")))
    (unless (file-exists? dir)
      (mkdir dir))
    (call-with-output-file (string-append dir "/trust.txt")
                           (lambda (port)
                             (display "contact=https://urutau-ltd.org/contact\n" port)
                             (display "datatrainingallowed=no" port)))
    (call-with-output-file (string-append dir "/gpc.json")
                           (lambda (port)
                             (display "{\n  \"gpc\": true,\n  \"lastUpdate\": \"2026-07-15\"\n}"
                                      port)))))

(write-well-known)
(format #t "well-known: trust.txt and gpc.json at ~a/.well-known~%" out-dir)
;;; guile-post.scm ends here.
