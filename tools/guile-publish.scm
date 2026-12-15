#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; guile-publish.scm --- post-process Org HTML and generate site pages -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces tools/publish.ts: wraps Emacs output with the site chrome, builds
;;; the wiki, home, archive, tag and author pages, and hands code blocks and
;;; OG metadata to the two small Deno helpers (highlight.js and Satori; both
;;; depend on JavaScript packages that have no Guile equivalent).

(use-modules (ice-9 format)
             (ice-9 regex)
             (ice-9 textual-ports)
             ((nyc) #:select (slugify))
             (site)
             (srfi srfi-1)
             (srfi srfi-13)
             (srfi srfi-19))

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define include-drafts? (equal? (getenv "URUTAU_DRAFTS") "include"))

(define all
  (filter (lambda (entry) (or include-drafts? (not (assoc-ref entry 'draft))))
          (docs)))

(define posts
  (sort (filter post-entry? all) by-date-desc))

(define pagination "<p>Mostrando la página 1 de 1.</p>")

;;; ------------------------------------------------------------------- helpers

(define (ensure-dir path)
  (unless (file-exists? path)
    (let ((parent (dirname path)))
      (unless (string=? parent path)
        (ensure-dir parent)))
    (catch #t (lambda () (mkdir path)) (lambda _ #t))))

(define (remove-tree path)
  (catch #t
    (lambda ()
      (cond
        [(not (file-exists? path)) #t]
        [(eq? (stat:type (stat path)) 'directory)
         (let* ((port (opendir path))
                (names
                 (let loop ((acc '()))
                   (let ((entry (readdir port)))
                     (if (eof-object? entry)
                         (begin (closedir port) (reverse acc))
                         (if (member entry '("." ".."))
                             (loop acc)
                             (loop (cons entry acc))))))))
           (for-each (lambda (name)
                       (remove-tree (string-append path "/" name)))
                     names)
           (catch #t (lambda () (rmdir path)) (lambda _ #t)))]
        [else (catch #t (lambda () (delete-file path)) (lambda _ #t))]))
    (lambda _ #t)))

(define (remove-first-title html)
  (let ((start (string-contains html "<h1 class=\"title\">")))
    (if (not start)
        html
        (let ((end (string-contains html "</h1>" start)))
          (if end
              (string-append (substring html 0 start)
                             (substring html (+ end 5)))
              html)))))

(define (strip-body-chrome raw description)
  (let* ((body-open (let loop ((start 0) (last #f))
                      (let ((hit (string-contains raw "<body" start)))
                        (if hit
                            (loop (+ hit 5) hit)
                            last))))
         (after-open (if body-open (+ body-open 5) 0))
         (gt (if body-open (string-contains raw ">" after-open) #f))
         (without-head (if gt (substring raw (+ gt 1)) raw))
         (close (string-contains without-head "</body>"))
         (inner (if close (substring without-head 0 close) without-head)))
    (replace-first inner "</h1>"
                   (string-append "</h1><p>" (esc description) "</p>"))))

(define (count-reading-words html)
  "Approximate Intl.Segmenter word count for a rendered article. Migrated
posts carry frozen reading_words; new posts use this fallback."
  (let* ((without-title
          (let ((start (string-contains html "<h1")))
            (if start
                (let ((gt (string-contains html ">" start))
                      (end (string-contains html "</h1>" start)))
                  (if (and gt end)
                      (string-append (substring html 0 start)
                                     (substring html (+ end 5)))
                      html))
                html)))
         (text without-title)
         (stripped (regexp-substitute/global
                    #f "<[^>]+>" text 'pre " " 'post))
         (decoded (regexp-substitute/global
                   #f "&[#a-z0-9]+;" stripped 'pre " " 'post)))
    (let ((len (string-length decoded)))
      (let loop ((i 0) (in-word #f) (words 0))
        (if (>= i len)
            words
            (let ((c (string-ref decoded i)))
              (if (or (char-alphabetic? c) (char-numeric? c)
                      (and (char=? c #\') in-word))
                  (if in-word
                      (loop (+ i 1) #t words)
                      (loop (+ i 1) #t (+ words 1)))
                  (loop (+ i 1) #f words))))))))

;;; --------------------------------------------------------- external helpers

(define highlight-input ".cache/highlight-in.json")
(define highlight-output ".cache/highlight-out")

(define (write-highlight-jobs jobs path)
  (call-with-output-file path
    (lambda (port)
      (display "[" port)
      (let loop ((rest jobs) (first? #t))
        (if (pair? rest)
            (let ((job (car rest)))
              (unless first? (display "," port))
              (display "{\"html\":" port)
              (display (json-string (car job)) port)
              (display ",\"examples\":" port)
              (display (if (cdr job) "true" "false") port)
              (display "}" port)
              (loop (cdr rest) #f))
            (display "]" port))))))

(define (run-highlight jobs)
  "Run highlight.js over every queued HTML string in one Deno process."
  (if (null? jobs)
      '()
      (begin
        (ensure-dir ".cache")
        (write-highlight-jobs jobs highlight-input)
        (let ((status (status:exit-val
                       (system* "deno" "run" "-P=publish" "tools/highlight.ts"
                                "--in" highlight-input
                                "--out" highlight-output))))
          (unless (and status (zero? status))
            (error "guile-publish: highlight.ts failed"))
          (let loop ((i 0) (acc '()))
            (if (= i (length jobs))
                (reverse acc)
                (loop (+ i 1)
                      (cons (slurp-file
                             (string-append highlight-output "/"
                                            (number->string i) ".html"))
                            acc))))))))

(define (write-og-manifest)
  (let ((path ".cache/og-manifest.json"))
    (ensure-dir ".cache")
    (call-with-output-file path
      (lambda (port)
        (display "[" port)
        (let loop ((rest posts) (first? #t))
          (if (pair? rest)
              (let ((entry (car rest)))
                (unless first? (display "," port))
                (display "{\"org\":" port)
                (display (json-string (assoc-ref entry 'org)) port)
                (display ",\"url\":" port)
                (display (json-string (assoc-ref entry 'url)) port)
                (display ",\"title\":" port)
                (display (json-string (assoc-ref entry 'title)) port)
                (display ",\"description\":" port)
                (display (json-string (assoc-ref entry 'description)) port)
                (display ",\"author\":" port)
                (display (json-string (assoc-ref entry 'author)) port)
                (display ",\"date\":" port)
                (display (json-string (assoc-ref entry 'date)) port)
                (display "}" port)
                (loop (cdr rest) #f))
              (display "]" port)))))))

(define (run-og)
  (write-og-manifest)
  (let ((status (status:exit-val
                 (system* "deno" "run" "-P=publish" "tools/og.ts"
                          "--manifest" ".cache/og-manifest.json"))))
    (unless (and status (zero? status))
      (error "guile-publish: og.ts failed"))))

;;; --------------------------------------------------------------- page queue

(define jobs '())
(define tasks '())

(define (queue! html examples task)
  (let ((index (length jobs)))
    (set! jobs (append jobs (list (cons html examples))))
    (set! tasks (append tasks (list (cons index task))))))

;;; ---------------------------------------------------------- regular pages

(for-each
 (lambda (entry)
   (let* ((file (published-path entry))
          (is-article? (string-prefix? "blog/articles/" file))
          (is-wiki-page? (let ((m (regexp-exec
                                   (make-regexp "^wiki/[^/]+/") file)))
                           (and m #t))))
     (unless (or is-article? is-wiki-page?)
       (let ((flat (try-read-public file)))
         (if (not flat)
             (let* ((rel (if (string-suffix? ".html" file)
                             (string-drop-right file 5)
                             file))
                    (dir (if (string-suffix? "/index" rel)
                             #f
                             (string-append rel "/index.html"))))
               (if (or (not dir) (not (try-read-public dir)))
                   (error "publish: missing " file)))
             (let* ((html (fix-links flat))
                    (html (if (string-contains html "<h2")
                              (promote-headings (remove-first-title html))
                              html))
                    (pre (inject-toc (anchor-headings html 1))))
               (queue!
                pre #t
                (lambda (highlighted)
                  (let ((meta (append
                               (list (cons 'type "website")
                                     (cons 'kind "website"))
                               entry)))
                    (write-public file
                                  (wrap (label-tables highlighted) meta)))))))))))
 all)

;;; ----------------------------------------------------------- wiki pages

(define wiki-projects '())

(define (wiki-name project-name index-title)
  (let ((base (or index-title project-name)))
    (let ((m (regexp-exec (make-regexp "[ \t]+[vV][0-9]+$") base)))
      (if m (substring base 0 (match:start m 0)) base))))

(define (project-href project-name slug)
  (if (string=? slug "index")
      (string-append "/wiki/" project-name "/")
      (string-append "/wiki/" project-name "/" slug "/")))

(define (read-dir-names path)
  (let ((port (opendir path)))
    (let loop ((acc '()))
      (let ((entry (readdir port)))
        (if (eof-object? entry)
            (begin (closedir port) (reverse acc))
            (if (member entry '("." ".."))
                (loop acc)
                (loop (cons entry acc))))))))

(define (directory? path)
  (and (file-exists? path)
       (eq? (stat:type (stat path)) 'directory)))

(define (wiki-entry o prefix plen)
  (let* ((rest (substring o plen))
         (slug (if (string-suffix? ".org" rest)
                   (string-drop-right rest 4)
                   rest))
         (title (org-title o))
         (entry (find (lambda (d)
                        (string=? (assoc-ref d 'org)
                                  (string-append "content/" o)))
                      all)))
    (list (cons 'slug slug)
          (cons 'title title)
          (cons 'doc entry))))

(define (wiki-links project-name sorted)
  (string-concatenate
   (map (lambda (p)
          (let* ((anch (string-append
                        "<a href=\""
                        (esc (project-href project-name
                                           (assoc-ref p 'slug)))
                        "\">"
                        (esc (assoc-ref p 'title))
                        "</a>")))
            (if (string=? (assoc-ref p 'slug) "index")
                (string-append "<li><strong>" anch "</strong></li>")
                (string-append "<li>" anch "</li>"))))
        sorted)))

(define (queue-wiki-page! entry project-name name links file)
  (let ((raw (try-read-public file)))
    (when raw
      (queue!
       (anchor-headings
        (fix-links (strip-body-chrome raw (assoc-ref entry 'description)))
        2)
       #f
       (lambda (highlighted)
         (let* ((content (label-tables highlighted))
                (body
                 (string-append
                  "<nav class=\"breadcrumbs\" aria-label=\"Breadcrumb\"><ol><li><a href=\"/wiki/\">Wiki</a></li><li><a href=\"/wiki/projects/"
                  project-name "/\">" (esc name)
                  "</a></li><li><span aria-current=\"page\">"
                  (esc (assoc-ref entry 'title))
                  "</span></li></ol></nav><section class=\"flex-switch\" style=\"--f-switch-threshold:72ch\"><article>"
                  content
                  "</article><aside class=\"flex-grow:1\" aria-label=\"Páginas del proyecto\"><div class=\"box\"><h2>"
                  (esc name)
                  "</h2><p>Navegación interna del proyecto.</p><nav aria-label=\"Navegación del proyecto\"><ul>"
                  links
                  "</ul></nav></div></aside></section>"))
                (meta (cons (cons 'kind "wiki") entry)))
           (write-public
            file
            (inject-toc
             (page (assoc-ref entry 'title)
                   (assoc-ref entry 'description)
                   (assoc-ref entry 'url)
                   body
                   meta)))))))))

(define wiki-orgs (org-files))

(when (directory? (string-append public-dir "/wiki"))
  (for-each
   (lambda (project-name)
     (let ((project-path (string-append public-dir "/wiki/" project-name)))
       (when (and (directory? project-path)
                  (not (string=? project-name "projects")))
         (let* ((prefix (string-append "wiki/" project-name "/"))
                (plen (string-length prefix))
                (orgs (filter
                       (lambda (o)
                         (and (string-prefix? prefix o)
                              (not (string-contains (substring o plen) "/"))))
                       wiki-orgs))
                (pages (map (lambda (o) (wiki-entry o prefix plen)) orgs))
                (index-page (find (lambda (p)
                                    (string=? (assoc-ref p 'slug) "index"))
                                  pages))
                (name (wiki-name project-name
                                 (and index-page
                                      (assoc-ref index-page 'title))))
                (sorted (sort pages
                              (lambda (a b)
                                (string<? (assoc-ref a 'title)
                                          (assoc-ref b 'title)))))
                (links (wiki-links project-name sorted)))
           (for-each
            (lambda (p)
              (let* ((slug (assoc-ref p 'slug))
                     (entry (assoc-ref p 'doc))
                     (file (string-append "wiki/" project-name "/" slug ".html")))
                (queue-wiki-page! entry project-name name links file)))
            pages)
           (set! wiki-projects
                 (append
                  wiki-projects
                  (list
                   (list
                    (cons 'slug project-name)
                    (cons 'display name)
                    (cons 'description
                          (if index-page
                              (assoc-ref (assoc-ref index-page 'doc) 'description)
                              ""))
                    (cons 'pages
                          (map (lambda (p)
                                 (list
                                  (cons 'slug (assoc-ref p 'slug))
                                  (cons 'title (assoc-ref p 'title))
                                  (cons 'url
                                        (project-href project-name
                                                      (assoc-ref p 'slug)))))
                               sorted))))))))))
   (read-dir-names (string-append public-dir "/wiki"))))

;;; --------------------------------------------------------------- posts

(define (post-meta-html entry words minutes)
  (let* ((tags (string-concatenate
                (map (lambda (tag)
                       (string-append
                        "<chip class=\"info\"><a href=\"/tags/"
                        (slugify tag) "/\">" (esc tag) "</a></chip>"))
                     (assoc-ref entry 'tags)))))
    (string-append
     "<p class=\"post-meta\">"
     (esc (assoc-ref entry 'description))
     "<br><strong>Escrito por</strong>: &nbsp;<chip><a href=\"/author/"
     (slugify (assoc-ref entry 'author))
     "/\">" (esc (assoc-ref entry 'author))
     "</a></chip>&nbsp; el: &nbsp; "
     (short-date (assoc-ref entry 'date))
     "<br><strong>Tiempo de lectura: " (number->string minutes)
     " minutos | " (number->string words)
     " palabras.</strong></p><div class=\"container\">Etiquetas:&nbsp;"
     tags "</div>")))

(for-each
 (lambda (entry)
   (call-with-values (lambda () (post-path entry))
     (lambda (type name)
       (when type
         (let* ((source (string-append "blog/articles/" type "/" name ".html"))
                (raw (try-read-public source)))
           (when raw
             (let* ((reading-words (assoc-ref entry 'reading-words))
                    (reading-minutes (assoc-ref entry 'reading-minutes))
                    (words (if (> reading-words 0)
                               reading-words
                               (count-reading-words raw)))
                    (minutes (if (> reading-minutes 0)
                                 reading-minutes
                                 (max 1 (quotient (+ words 274) 275))))
                    (meta (post-meta-html entry words minutes))
                    (doc (cons (cons 'type "article") entry))
                    (pre (inject-toc
                          (anchor-headings
                           (fix-links (wrap-post raw doc))
                           2))))
               (queue!
                pre #t
                (lambda (highlighted)
                  (let* ((html (label-tables highlighted))
                         (with-meta (if (string-contains html "post-meta")
                                        html
                                        (replace-first html "</h1>"
                                                       (string-append
                                                        "</h1>" meta)))))
                    (write-public source with-meta)
                    (write-public
                     (string-append "posts/" type "/" name "/index.html")
                     with-meta)))))))))))
 posts)

;;; --------------------------------------------------------- run batch jobs

(let ((results (run-highlight jobs)))
  (for-each (lambda (task)
              ((cdr task) (list-ref results (car task))))
            tasks))

;;; ------------------------------------------------------- generated pages

(define (home-card entry i)
  (string-append
   "<article class=\"box flex-grow:2\" aria-labelledby=\"home-"
   (number->string i) "\"><h2 id=\"home-" (number->string i) "\">"
   (esc (assoc-ref entry 'title)) "</h2><h3>"
   (esc (assoc-ref entry 'description))
   "</h3><hr><div class=\"margin-block\">Autor:&nbsp;<chip><a href=\"/author/"
   (slugify (assoc-ref entry 'author)) "/\">"
   (esc (assoc-ref entry 'author))
   "</a></chip></div><div class=\"margin-block\">"
   (string-concatenate
    (map (lambda (tag)
           (string-append "<chip class=\"info\"><a href=\"/tags/"
                          (slugify tag) "/\">" (esc tag) "</a></chip>"))
         (assoc-ref entry 'tags)))
   "</div><p>"
   (esc (let ((sample (assoc-ref entry 'sample)))
          (if (string-null? sample)
              (assoc-ref entry 'description)
              sample)))
   "</p><a href=\"" (assoc-ref entry 'url)
   "\">Leer más...</a></article>"))

(define (take-n list n)
  (let loop ((rest list) (i 0) (acc '()))
    (if (or (null? rest) (= i n))
        (reverse acc)
        (loop (cdr rest) (+ i 1) (cons (car rest) acc)))))

(write-public
 "index.html"
 (page
  "¡Bienvenid@!"
  "Portada de Urutaú Limited con acceso a publicaciones recientes y secciones principales del sitio."
  "/"
  (string-append
   "<h1>¡Bienvenid@!</h1><p>Este sitio web es un espacio personal donde recopilaré diversos tipos de información, externa y propia.</p><p>Consulta las últimas publicaciones del blog aquí. Puedes usar la barra de navegación lateral para consultar otros lugares en el sitio web.<br><br>¡Gracias por tu visita!</p><div class=\"container margin\"><div id=\"search\"></div></div><section><div class=\"flex-row flex-wrap:wrap\">"
   (string-concatenate
    (let loop ((rest (take-n posts 3)) (i 0) (acc '()))
      (if (null? rest)
          (reverse acc)
          (loop (cdr rest) (+ i 1)
                (cons (home-card (car rest) i) acc)))))
   "</div></section>")))

(write-public
 "posts/index.html"
 (bare-page
  "Archivo de publicación"
  "Archivo del blog de Urutaú Limited con todas las publicaciones ordenadas por fecha."
  "/posts/"
  (feed "Archivo de publicación" posts pagination)))

(define tags
  (group-by posts (lambda (entry)
                    (map slugify (assoc-ref entry 'tags)))))

(for-each
 (lambda (group)
   (let* ((k (car group))
          (list (cdr group))
          (first (car list))
          (label (or (find (lambda (tag) (string=? (slugify tag) k))
                           (assoc-ref first 'tags))
                     k))
          (title (string-append "Posts etiquetados como " label)))
     (write-public
      (string-append "tags/" k "/index.html")
      (page
       (string-append "Posts con la etiqueta: " label)
       (string-append "Archivo de publicaciones etiquetadas como " label ".")
       (string-append "/tags/" k "/")
       (link-list title list)))))
 tags)

(define authors
  (group-by posts (lambda (entry)
                    (list (slugify (assoc-ref entry 'author))))))

(for-each
 (lambda (group)
   (let* ((k (car group))
          (list (cdr group))
          (first (car list))
          (author (assoc-ref first 'author))
          (title (string-append "Artículos escritos por: " author)))
     (write-public
      (string-append "author/" k "/index.html")
      (page
       title
       (string-append "Archivo de publicaciones escritas por " author ".")
       (string-append "/author/" k "/")
       (link-list title list)))))
 authors)

(define project-cards
  (let loop ((rest wiki-projects) (i 0) (acc '()))
    (if (null? rest)
        (string-concatenate (reverse acc))
        (let* ((p (car rest))
               (pages (assoc-ref p 'pages))
               (card-pages
                (string-concatenate
                 (map (lambda (page)
                        (string-append "<li><a href=\""
                                       (esc (assoc-ref page 'url)) "\">"
                                       (esc (assoc-ref page 'title))
                                       "</a></li>"))
                      pages))))
          (loop
           (cdr rest) (+ i 1)
           (cons
            (string-append
             "<article class=\"box flex-grow:1\" aria-labelledby=\"project-"
             (number->string i) "\"><h2 id=\"project-" (number->string i)
             "\"><a href=\"/wiki/projects/"
             (esc (assoc-ref p 'slug)) "/\">"
             (esc (assoc-ref p 'display))
             "</a></h2><p><strong>" (number->string (length pages))
             " páginas</strong></p><p>"
             (esc (assoc-ref p 'description))
             "</p><ul class=\"list-of-links\">"
             card-pages "</ul></article>")
            acc))))))

(write-public
 "wiki/index.html"
 (page
  "Wiki"
  "Bienvenid@ a la wiki de Urutaú Limited."
  "/wiki/"
  (string-append
   "<div class=\"margin:auto\"><div id=\"search\"></div></div><section class=\"flex-switch\" style=\"--f-switch-threshold:72ch\"><article><h1>Wiki</h1><p>Bienvenid@ a la wiki de Urutaú Limited.</p><p>En esta página se encuentra toda la documentación de nuestros proyectos en formato wiki. Aquí actualizaremos los instructivos o guías de uso del software que hemos publicado.</p><div class=\"flex-switch\"><section class=\"box\"><h2>Proyectos</h2><div class=\"flex-column\">"
   project-cards
   "</div></section></div></article></section>")
  (list (cons 'kind "wiki"))))

(define (wiki-project-page-title p)
  (string-append "Wiki del proyecto: " (assoc-ref p 'display)))

(for-each
 (lambda (p)
   (let* ((display (assoc-ref p 'display))
          (title (wiki-project-page-title p))
          (description
           (string-append "Índice de páginas wiki disponibles para " display "."))
          (list
           (string-concatenate
            (map (lambda (page)
                   (string-append "<li><a href=\""
                                  (esc (assoc-ref page 'url)) "\">"
                                  (esc (assoc-ref page 'title))
                                  "</a></li>"))
                 (assoc-ref p 'pages)))))
     (write-public
      (string-append "wiki/projects/" (assoc-ref p 'slug) "/index.html")
      (page
       title description
       (string-append "/wiki/projects/" (assoc-ref p 'slug) "/")
       (string-append "<h1>" (esc title) "</h1><p>" (esc description)
                      "</p><ul>" list "</ul>")))))
 wiki-projects)

;;; ------------------------------------------------------- OG cards & layout

(run-og)

(for-each
 (lambda (entry)
   (let ((url (assoc-ref entry 'url)))
     (unless (string=? url "/")
       (call-with-values (lambda () (post-path entry))
         (lambda (type name)
           (if type
               (let ((flat (string-append public-dir "/blog/articles/"
                                          type "/" name ".html")))
                 (catch #t (lambda () (delete-file flat)) (lambda _ #t)))
               (let* ((org (assoc-ref entry 'org))
                      (rel (if (string-prefix? "content/" org)
                               (substring org (string-length "content/"))
                               org))
                      (rel (if (string-suffix? ".org" rel)
                               (string-drop-right rel 4)
                               rel)))
                 (unless (or (member rel '("404" "offline"))
                             (string-suffix? "/index" rel))
                   (let ((flat (string-append public-dir "/" rel ".html")))
                     (let ((content (try-read-public (string-append rel ".html"))))
                       (when content
                         (write-public (string-append rel "/index.html") content)
                         (catch #t
                           (lambda () (delete-file flat))
                           (lambda _ #t)))))))))))))
 all)

;; Pages earlier builds of this port served that the live site does not.
(for-each (lambda (stale)
            (remove-tree (string-append public-dir "/" stale)))
          '("tags/index.html" "blog" "about/javascript.html"))

;; Drop canonical post directories for drafts or removed posts left by a
;; previous dev export; production must never ship them.
(let ((kept
       (map (lambda (entry)
              (call-with-values (lambda () (post-path entry))
                (lambda (type name) (string-append type "/" name))))
            posts)))
  (when (file-exists? (string-append public-dir "/posts"))
    (let* ((types-port (opendir (string-append public-dir "/posts")))
           (types
            (let loop ((acc '()))
              (let ((entry (readdir types-port)))
                (if (eof-object? entry)
                    (begin (closedir types-port) (reverse acc))
                    (if (member entry '("." ".."))
                        (loop acc)
                        (loop (cons entry acc))))))))
      (for-each
       (lambda (type)
         (let ((type-dir (string-append public-dir "/posts/" type)))
           (when (and (file-exists? type-dir)
                      (eq? (stat:type (stat type-dir)) 'directory))
             (let* ((port (opendir type-dir))
                    (names
                     (let loop ((acc '()))
                       (let ((entry (readdir port)))
                         (if (eof-object? entry)
                             (begin (closedir port) (reverse acc))
                             (if (member entry '("." ".."))
                                 (loop acc)
                                 (loop (cons entry acc))))))))
               (for-each
                (lambda (name)
                  (let ((path (string-append type-dir "/" name)))
                    (when (and (eq? (stat:type (stat path)) 'directory)
                               (not (member (string-append type "/" name)
                                            kept)))
                      (remove-tree path))))
                names)))))
       types))))

(format #t "publish: ~a documents, ~a articles, ~a tags~%"
        (length all) (length posts) (length tags))
;;; guile-publish.scm ends here.
