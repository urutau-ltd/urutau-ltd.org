#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; guile-labels.scm --- write /jslicense/ from the Vite LibreJS table -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces tools/labels.ts.  Runs after `deno task build`, because the
;;; web-labels fragment only exists once Vite and the LibreJS plugin have run.

(use-modules (ice-9 format)
             (site)
             (srfi srfi-13))

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define table-file "assets/about/javascript.html")

(define (extract-table labels)
  "The first <table>…</table> fragment, or an empty string."
  (if (not (string-contains labels "<table"))
      ""
      (let* ((start (string-contains labels "<table"))
             (end (string-contains labels "</table>" start)))
        (if end
            (substring labels start (+ end (string-length "</table>")))
            ""))))

(define (basename path)
  (let ((slash (string-rindex path #\/)))
    (if slash (substring path (+ slash 1)) path)))

(define (row path)
  (string-append
   "<tr><td><a href=\"" path "\">" (basename path)
   "</a></td><td><a rel=\"license\" href=\"https://www.gnu.org/licenses/agpl-3.0.html\">GNU Affero General Public License version 3 or later</a></td><td><a href=\""
   path "\">Source</a></td></tr>"))

(define (fixed-table table)
  (let* ((extra
          (string-concatenate
           (map row (list "/js/theme-init.js"
                          "/js/register-sw.js"
                          "/js/contact-reveal.js"))))
         (fixed
          (string-replace-all table "href=\"../site.js\""
                              "href=\"/assets/site.js\""))
         (fixed (string-replace-all fixed
                                    "<td></td>"
                                    "<td><a href=\"/assets/site.js\">Source</a></td>"))
         (fixed (string-replace-all
                 fixed
                 "<td><a href=\"https://www.gnu.org/licenses/agpl-3.0.html\">"
                 "<td><a rel=\"license\" href=\"https://www.gnu.org/licenses/agpl-3.0.html\">")))
    (replace-first fixed "</tbody>" (string-append extra "</tbody>"))))

(define (write-labels)
  (let ((labels (try-read-public table-file)))
    (if (not labels)
        #f
        (begin
          (write-public
           "jslicense/index.html"
           (page
            "JavaScript License Information"
            "Información de licencias y código fuente de los archivos JavaScript usados en el sitio."
            "/jslicense/"
            (string-append "<h1>JavaScript License Information</h1>"
                           (fixed-table (extract-table labels)))))
          #t))))

(if (write-labels)
    (format #t "labels: jslicense written~%")
    (begin
      (format (current-error-port)
              "labels: ~a missing; run deno task build first~%" table-file)
      (exit 1)))
;;; guile-labels.scm ends here.
