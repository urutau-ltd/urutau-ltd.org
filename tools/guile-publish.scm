#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; guile-publish.scm --- post-process Org HTML and generate site pages -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces tools/publish.ts and merges the old guile-post/search/labels
;;; scripts: wraps Emacs output with the site chrome, builds the wiki, home,
;;; archive, tag and author pages, hand off code blocks and OG metadata to
;;; the two small Deno helpers (highlight.js and Satori), then writes the
;;; sitemap, feeds and search index. `--labels` writes /jslicense/ after the
;;; Vite build.

(use-modules (ice-9 format)
             (ice-9 regex)
             (ice-9 textual-ports)
             (json)
             ((nyc) #:select (slugify))
             (site)
             (srfi srfi-1)
             (srfi srfi-13)
             (srfi srfi-19))

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

;;; ------------------------------------------------------------------ labels

(define labels-table-file "assets/about/javascript.html")

(define (labels-extract-table labels)
  "The first <table>…</table> fragment, or an empty string."
  (if (not (string-contains labels "<table"))
    ""
    (let* ((start (string-contains labels "<table"))
           (end (string-contains labels "</table>" start)))
      (if end
        (substring labels start (+ end (string-length "</table>")))
        ""))))

(define (labels-basename path)
  (let ((slash (string-rindex path #\/)))
    (if slash (substring path (+ slash 1)) path)))

(define (labels-row path)
  (string-append
   "<tr><td><a href=\"" path "\">" (labels-basename path)
   "</a></td><td><a rel=\"license\" href=\"https://www.gnu.org/licenses/agpl-3.0.html\">GNU Affero General Public License version 3 or later</a></td><td><a href=\""
   path "\">Source</a></td></tr>"))

(define (labels-fixed-table table)
  (let* ((extra
          (string-concatenate
           (map labels-row (list "/js/theme-init.js"
                                 "/js/register-sw.js"
                                 "/js/contact-reveal.js"))))
         (href-fixed
          (string-replace-all table "href=\"../site.js\""
                              "href=\"/assets/site.js\""))
         (source-fixed (string-replace-all href-fixed
                                           "<td></td>"
                                           "<td><a href=\"/assets/site.js\">Source</a></td>"))
         (license-fixed (string-replace-all
                         source-fixed
                         "<td><a href=\"https://www.gnu.org/licenses/agpl-3.0.html\">"
                         "<td><a rel=\"license\" href=\"https://www.gnu.org/licenses/agpl-3.0.html\">")))
    (replace-first license-fixed "</tbody>" (string-append extra "</tbody>"))))

(define (write-labels)
  (let ((source-table (try-read-public labels-table-file)))
    (if source-table
      (begin
        (write-public
         "jslicense/index.html"
         (page
          "JavaScript License Information"
          "Información de licencias y código fuente de los archivos JavaScript usados en el sitio."
          "/jslicense/"
          (string-append "<h1>JavaScript License Information</h1>"
                         (labels-fixed-table (labels-extract-table source-table)))))
        #t)
      #f)))

(let ((args (cdr (command-line))))
  (when (and (pair? args) (string=? (car args) "--labels"))
    (if (write-labels)
      (begin (format #t "labels: jslicense written~%") (exit 0))
      (begin
        (format (current-error-port)
                "labels: ~a missing; run deno task build first~%"
                labels-table-file)
        (exit 1)))))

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
  (let ((payload
         (list->vector
          (map (lambda (job)
                 (list (cons 'html (car job))
                       (cons 'examples (cdr job))))
               jobs))))
    (call-with-output-file path
                           (lambda (port)
                             (display (json-string payload) port)))))

(define (run-highlight jobs)
  "Run highlight.js over every queued HTML string in one Deno process."
  (if (null? jobs)
    '()
    (begin
      (ensure-dir ".cache")
      (write-highlight-jobs jobs highlight-input)
      (let ((status (status:exit-val
                     (system* "deno" "run" "-P=publish" "tools/highlight.js"
                              "--in" highlight-input
                              "--out" highlight-output))))
        (unless (and status (zero? status))
          (error "guile-publish: highlight.js failed"))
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
                             (display
                              (json-string
                               (list->vector
                                (map (lambda (entry)
                                       (list (cons 'org (assoc-ref entry 'org))
                                             (cons 'url (assoc-ref entry 'url))
                                             (cons 'title (assoc-ref entry 'title))
                                             (cons 'description (assoc-ref entry 'description))
                                             (cons 'author (assoc-ref entry 'author))
                                             (cons 'date (assoc-ref entry 'date))))
                                     posts)))
                              port)))))

(define (run-og)
  (write-og-manifest)
  (let ((status (status:exit-val
                 (system* "deno" "run" "-P=publish" "tools/og.js"
                          "--manifest" ".cache/og-manifest.json"))))
    (unless (and status (zero? status))
      (error "guile-publish: og.js failed"))))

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
             (when (or (not dir) (not (try-read-public dir)))
               (error "publish: missing " file)))
           (let* ((linked (fix-links flat))
                  (html (if (string-contains linked "<h2")
                          (promote-headings (remove-first-title linked))
                          linked))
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

(define (wrapped-page? raw)
  "True when RAW is a finished page that already carries site chrome.
Wiki index pages are written to the same path Emacs exports raw HTML to, so a
dev post-process that only exported another file would wrap them again."
  (and (string-contains raw "<div class=\"sidebar-layout\">")
    (string-contains raw "<link rel=\"jslicense\" href=\"/jslicense/\">")))

(define (queue-wiki-page! entry project-name name links file)
  (let ((raw (try-read-public file)))
    (when (and raw (not (wrapped-page? raw)))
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
                    (org-rel (if (string-prefix? "content/" org)
                               (substring org (string-length "content/"))
                               org))
                    (rel (if (string-suffix? ".org" org-rel)
                           (string-drop-right org-rel 4)
                           org-rel)))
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

;;; ------------------------------------------------------- sitemap and feeds

(define sitemap-out (string-append public-dir "/sitemap.xml"))
(define rss-out (string-append public-dir "/posts.rss"))
(define json-out (string-append public-dir "/posts.json"))

(define (mtime path)
  (catch #t (lambda () (stat:mtime (stat path))) (lambda args 0)))

(define (iso seconds)
  (date->string
   (time-utc->date (make-time time-utc 0 seconds) 0)
   "~Y-~m-~dT~H:~M:~S.000Z"))

(define (latest entries)
  (if (null? entries)
    0
    (apply max (map (lambda (entry) (mtime (assoc-ref entry 'org)))
                    entries))))

(define (hash-values table)
  (let ((out '()))
    (hash-for-each (lambda (key value) (set! out (cons (cons key value) out)))
                   table)
    out))

(define (entry-date entry) (assoc-ref entry 'date))

;; URL -> lastmod.  Documents first, generated pages afterwards; an existing
;; URL keeps its first (document) value.
(define sitemap-entries (make-hash-table))

(define (add-sitemap-entry! url seconds)
  (unless (hash-ref sitemap-entries url)
    (hash-set! sitemap-entries url (iso seconds))))

(for-each
 (lambda (entry)
   (let ((url (assoc-ref entry 'url)))
     (unless (string=? url "/404.html")
       (add-sitemap-entry! url (mtime (assoc-ref entry 'org))))))
 all)

(define (add-generated! url list)
  (unless (hash-ref sitemap-entries url)
    (hash-set! sitemap-entries url (iso (latest list)))))

(add-generated! "/" posts)
(add-generated! "/posts/" posts)
(add-generated! "/wiki/" all)
(add-generated! "/jslicense/" all)

(for-each
 (lambda (group)
   (add-generated! (string-append "/tags/" (car group) "/") (cdr group)))
 (group-by posts (lambda (entry) (map slugify (assoc-ref entry 'tags)))))

(for-each
 (lambda (group)
   (add-generated! (string-append "/author/" (car group) "/") (cdr group)))
 (group-by posts (lambda (entry)
                   (list (slugify (assoc-ref entry 'author))))))

(for-each
 (lambda (entry)
   (let ((url (assoc-ref entry 'url)))
     (let ((match (string-match "^/wiki/([^/]+)/$" url)))
       (when match
         (add-generated! (string-append "/wiki/projects/"
                                        (match:substring match 1)
                                        "/")
                         all)))))
 all)

(define ordered-sitemap
  (sort (hash-values sitemap-entries)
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
                                    site-url (car entry) (cdr entry)))
                          ordered-sitemap)
                         (display "</urlset>\n" port)))

(format #t "sitemap: ~a URLs at ~a~%" (length ordered-sitemap) sitemap-out)

(define xml-escape
  (lambda (value)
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
         value)))))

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
  (let* ((rel (substring (assoc-ref entry 'org)
                         (string-length "content/blog/articles/")))
         (slash (string-index rel #\/)))
    (values (substring rel 0 slash)
            (string-drop-right (substring rel (+ slash 1)) 4))))

(define (feed-body entry)
  "Article body as it ships on the page, minus metadata and tag chips."
  (call-with-values (lambda () (post-parts entry))
    (lambda (type name)
      (let* ((path (string-append public-dir "/posts/" type "/" name
                                  "/index.html"))
             (html (if (file-exists? path) (slurp-file path) ""))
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
  (let* ((url (string-append site-url (assoc-ref entry 'url)))
         (date (entry-date entry))
         (body (string-replace-all
                (string-replace-all (feed-body entry)
                                    "href=\"#"
                                    (string-append "href=\"" url "#"))
                "src=\"/"
                (string-append "src=\"" site-url "/"))))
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
   "    <link>" site-url "/</link>\n"
   "    <atom:link href=\"" site-url "/posts.rss\" rel=\"self\" "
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

(define (json-item entry)
  (let* ((url (string-append site-url (assoc-ref entry 'url)))
         (date (entry-date entry)))
    (append
     (list (cons "id" url)
           (cons "url" url)
           (cons "title" (assoc-ref entry 'title))
           (cons "language" "es")
           (cons "content_html" (feed-body entry)))
     (if (string-null? date)
       '()
       (list (cons "date_published"
                   (string-append date "T00:00:00.000Z"))))
     (list (cons "tags" (list->vector (assoc-ref entry 'tags)))))))

(define json-feed
  (scm->json-string
   (list (cons "version" "https://jsonfeed.org/version/1.1")
         (cons "home_page_url" (string-append site-url "/"))
         (cons "feed_url" (string-append site-url "/posts.json"))
         (cons "language" "es")
         (cons "authors" (vector (list (cons "name" "FuncProgLinux"))))
         (cons "items" (list->vector (map json-item posts))))
   #:pretty #f))

(call-with-output-file json-out
                       (lambda (port) (display json-feed port)))

(format #t "feeds: ~a posts at ~a and ~a~%" (length posts) rss-out json-out)

;;; ------------------------------------------------------------------- search

(define search-cache-version "search-text-v1")
(define search-cache-root ".cache/search")

(define (read-public rel)
  (let ((path (string-append public-dir "/" rel)))
    (if (file-exists? path) (slurp-file path) "")))

(define (search-cache-file rel)
  (string-append search-cache-root "/" rel ".txt"))

(define (search-cache-key html)
  (format #f "~a ~a ~a" search-cache-version (string-hash html)
          (string-length html)))

(define (search-read-cached-text rel html)
  (catch #t
         (lambda ()
           (call-with-input-file (search-cache-file rel)
                                 (lambda (port)
                                   (and (equal? (get-line port) (search-cache-key html))
                                     (get-string-all port)))))
         (lambda _ #f)))

(define (search-write-cached-text rel html text)
  (catch #t
         (lambda ()
           (let ((file (search-cache-file rel)))
             (ensure-dir (dirname file))
             (call-with-output-file file
                                    (lambda (port)
                                      (display (search-cache-key html) port)
                                      (newline port)
                                      (display text port)))))
         (lambda _ #f)))

(define (text-for-url url)
  (let* ((rel (published-file url))
         (path (string-append public-dir "/" rel)))
    (if (file-exists? path)
      (let ((html (slurp-file path)))
        (or (search-read-cached-text rel html)
          (let ((text (text-of html)))
            (search-write-cached-text rel html text)
            text)))
      "")))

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
         (spaced (regexp-substitute/global #f "§" decoded
                                           (quote pre) " " (quote post))))
    (collapse-space spaced)))

(define (published-file url)
  (let ((clean (string-trim url #\/)))
    (cond
      [(string=? url "/") "index.html"]
      [(string-suffix? "/" url) (string-append clean "index.html")]
      [else clean])))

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
    (or (find (lambda (tag) (string=? (slugify tag) slug))
              (assoc-ref first 'tags))
      slug)))

(define (archive-entry url title description)
  (list (cons 'url url)
        (cons 'title title)
        (cons 'description description)
        (cons 'tags '())))

(define (search-index-entry entry)
  (let* ((description (string-trim (assoc-ref entry 'description)))
         (text (text-for-url (assoc-ref entry 'url)))
         (tags (filter (lambda (tag) (not (string-null? tag)))
                       (map string-trim-both (assoc-ref entry 'tags)))))
    (list (cons 'title (string-trim (assoc-ref entry 'title)))
          (cons 'url (assoc-ref entry 'url))
          (cons 'description description)
          (cons 'tags (list->vector tags))
          (cons 'text (if (string-null? text) description text)))))

(define (write-search)
  (let* ((search-tags
          (group-ordered posts
                         (lambda (entry)
                           (map slugify (assoc-ref entry 'tags)))))
         (search-authors
          (group-ordered posts
                         (lambda (entry)
                           (list (slugify (assoc-ref entry 'author))))))
         (archive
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
                search-tags)
           (map (lambda (group)
                  (archive-entry
                   (string-append "/author/" (car group) "/")
                   (format #f "Artículos escritos por: ~a"
                           (assoc-ref (cadr group) 'author))
                   (format #f "Archivo de publicaciones escritas por ~a."
                           (assoc-ref (cadr group) 'author))))
                search-authors)))
         (index (list->vector
                 (map search-index-entry (append all archive)))))
    (call-with-output-file (string-append public-dir "/search.json")
                           (lambda (port)
                             (display (scm->json-string index #:pretty #f) port)))
    (length all)))

(define search-count (write-search))
(format #t "search: ~a documents at ~a/search.json~%" search-count public-dir)

(define (write-well-known)
  "Write the trust.txt and gpc.json that v1's wellKnown plugin generated."
  (let ((dir (string-append public-dir "/.well-known")))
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
(format #t "well-known: trust.txt and gpc.json at ~a/.well-known~%"
        public-dir)
;;; guile-publish.scm ends here.
