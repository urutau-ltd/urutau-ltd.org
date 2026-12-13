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
;; Dev republishes only changed Org files; a clean build, a forced preview, a
;; site.el edit or a new/deleted source still exports every page.  The home page
;; is written by tools/publish.ts after Emacs, so it doubles as the build stamp.
(defun site--org-files ()
    "Every Org source in the project, sorted, to notice additions/removals."
    (sort (mapcar #'expand-file-name
                  (directory-files-recursively "content" "\\.org\\'"))
          #'string<))

(defun site--org-stamp ()
    (expand-file-name "urutau-org-files" org-publish-timestamp-directory))

(defun site--org-files-changed-p ()
    (let* ((stamp (site--org-stamp))
           (old (and (file-exists-p stamp)
                     (with-temp-buffer
                       (insert-file-contents stamp)
                       (split-string (buffer-string) "\n" t))))
           (new (site--org-files)))
      (not (equal old new))))

(defun site--write-org-stamp ()
    (let ((stamp (site--org-stamp)))
      (make-directory (file-name-directory stamp) t)
      (with-temp-file stamp
        (insert (mapconcat #'identity (site--org-files) "\n") "\n"))))

(defun site--force-publish-p ()
    (or (getenv "URUTAU_FORCE")
        (site--org-files-changed-p)
        (not (file-exists-p "public/index.html"))
        (file-newer-than-file-p "site.el" "public/index.html")))

;; A dev watcher can ask for one file; everything else keeps the
;; incremental/forced project-wide path.
(let ((file (getenv "URUTAU_FILE"))
      (files (getenv "URUTAU_FILES")))
  (cond
   ((and files (> (length files) 0))
    (let ((org-publish-use-timestamps-flag nil))
      (dolist (f (split-string files ":" t))
        (org-publish-file (expand-file-name f)
                          (assoc "site" org-publish-project-alist)))))
   ((and file (> (length file) 0))
    (let ((org-publish-use-timestamps-flag nil))
      (org-publish-file (expand-file-name file)
                        (assoc "site" org-publish-project-alist))))
   (t
    (org-publish-all (site--force-publish-p))
    (site--write-org-stamp))))
;; assets/static/ is the only committed asset tree; Emacs copies it into public/.
(defun site--copy-tree (from to)
    "Copy every file under FROM into TO, keeping relative paths."
    (dolist (src (directory-files-recursively from "."))
        (let* ((dst (expand-file-name (file-relative-name src from) to)))
            (unless (file-exists-p (file-name-directory dst))
                (make-directory (file-name-directory dst) t))
            (unless (and (file-exists-p dst)
                         (not (file-newer-than-file-p src dst)))
                (copy-file src dst t)))))

(unless (getenv "URUTAU_SKIP_ASSETS")
  (site--copy-tree "assets/static" "public")
  ;;; The old PWA layout flattened assets/static/pwa into the site root, which
  ;;; is where manifest.json expects icon-*.png, ios/ and android/.
  (site--copy-tree "assets/static/pwa" "public"))

(provide 'site)
;;; site.el ends here.
