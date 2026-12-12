;;; site.el --- own Org publisher for urutau-ltd.org -*- lexical-binding: t -*-
;;
;;; Commentary:
;;
;; This file contains the build script for publishing this site in Emacs Lisp.
;; This takes org-mode files and converts them into HTML simlar to the one
;; used in the v1-first-light of this site.
;;
;;; Code:
(require 'ox-publish)
;; All page chrome (sidebar, footer, <main>) is injected by tools/publish.ts,
;; so Emacs emits content only and the markup exists in exactly one place.
(setq org-html-doctype "html5"
      org-export-default-language "es"
      org-export-with-keywords nil
      org-html-with-latex nil
      org-html-viewport nil
      org-html-meta-tags nil
      org-html-head-include-default-style nil
      org-html-head-include-scripts nil
      org-html-preamble nil
      org-html-postamble nil
      ;; Code is highlighted by highlight.js in tools/publish.ts.  A nil output
      ;; type makes Org emit plain text instead of requiring htmlize, which is
      ;; deliberately absent from manifest.scm.
      org-html-htmlize-output-type nil
      ;; v1 emitted <em>/<strong> for Markdown emphasis.
      org-html-text-markup-alist '((bold . "<strong>%s</strong>")
                                   (italic . "<em>%s</em>")
                                   (underline . "<span class=\"underline\">%s</span>")
                                   (strike-through . "<del>%s</del>")
                                   (code . "<code>%s</code>")
                                   (verbatim . "<code>%s</code>")))
(setq org-publish-project-alist
      '(("site"
         :base-directory "./content"
         :base-extension "org"
         :publishing-directory "./public"
         :recursive t
         :publishing-function org-html-publish-to-html
         :section-numbers nil
         :with-toc nil
         :html-head "")))
(org-publish-all t)
;; assets/static/ is the only committed asset tree; Emacs copies it into public/.
(defun site--copy-tree (from to)
    "Copy every file under FROM into TO, keeping relative paths."
    (dolist (src (directory-files-recursively from "."))
        (let* ((dst (expand-file-name (file-relative-name src from) to)))
            (unless (file-exists-p (file-name-directory dst))
                (make-directory (file-name-directory dst) t))
            (copy-file src dst t))))

(site--copy-tree "assets/static" "public")
;;; The old PWA layout flattened assets/static/pwa into the site root, which
;;; is where manifest.json expects icon-*.png, ios/ and android/.
(site--copy-tree "assets/static/pwa" "public")

(provide 'site)
;;; site.el ends here.
