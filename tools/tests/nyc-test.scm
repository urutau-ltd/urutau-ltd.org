;;; nyc-test.scm --- SRFI-64 tests for (nyc) -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Run: guile -L tools/lib tools/tests/nyc-test.scm

(use-modules (ice-9 format)
             (code-tools)
             (nyc)
             (site)
             (srfi srfi-1)
             (srfi srfi-64))

(define (document . lines) (string-join lines "\n"))

(test-begin "nyc")

(test-equal "keywords are parsed case-insensitively"
  "Hola"
  (assoc-ref (parse-keywords "#+title: Hola") "title"))

(test-equal "slugs drop accents and punctuation"
  "los-taumaturgos-del-silicio"
  (slugify "Los taumaturgos del silicio"))

(test-equal "slugs remove punctuation like the site slug"
  "foobar"
  (slugify "  foo.bar  "))

(test-equal "slugs trim trailing accented punctuation"
  "acentos"
  (slugify "  ¿Acentos?  "))

(test-equal "slugs collapse hyphens"
  "foo-bar-baz"
  (slugify "foo--bar  baz"))

(test-equal "set-keyword replaces an existing value"
  "#+title: A\n#+draft: true"
  (set-keyword "#+title: A\n#+draft: false" "draft" "true"))

(test-equal "org-body drops the keyword header"
  "* Hola\ncuerpo"
  (org-body "#+title: A\n#+date: 2026-01-01\n\n* Hola\ncuerpo"))

(test-equal "keyword order is reported"
  '("title" "date")
  (keyword-order "#+title: A\n#+date: 2026-01-01"))

(test-equal "keyword values are trimmed"
  "2026-07-30"
  (assoc-ref (parse-keywords "#+date:   2026-07-30  ") "date"))

(test-assert "a plain address is detected"
  (if (plain-email? "escribe a persona@example.org") #t #f))

(test-assert "an encoded address is not a plain one"
  (not (plain-email? "escribe a persona arroba example punto org")))

(test-equal "a document without title is an issue"
  1
  (length (check-text "content/x.org" "sin cabecera")))

(let ((issues (check-text "content/blog/articles/t/x.org" "#+title: T")))
  (test-equal "a post without date is an error"
    1
    (count (lambda (item) (string=? "error" (assoc-ref item 'level)))
           issues)))

(test-equal "a clean post has no issues"
  '()
  (check-text "content/blog/articles/t/x.org"
              (document "#+title: T" "#+description: D"
                        "#+date: 2026-01-01")))

(test-equal "a clean sectionless post has no issues"
  '()
  (check-text "content/blog/articles/suelto.org"
              (document "#+title: T" "#+description: D"
                        "#+date: 2026-01-01")))

(test-equal "a draft without date is only a warning"
  0
  (count (lambda (item)
           (string=? "error" (assoc-ref item 'level)))
         (check-text "content/blog/articles/suelto.org"
                     (document "#+title: T" "#+draft: true"))))

(test-equal "sectionless articles map to /posts/<slug>/"
  "/posts/suelto/"
  (url-of "content/blog/articles/suelto.org"))

(test-equal "sectioned articles keep /posts/<type>/<slug>/"
  "/posts/tutorials/guia/"
  (url-of "content/blog/articles/tutorials/guia.org"))

(test-equal "a sectionless post path has no type"
  '(#f "suelto")
  (call-with-values
    (lambda () (post-path (list (cons 'url "/posts/suelto/"))))
    list))

(test-assert "a sectionless post is a post and the archive is not"
  (and (post-entry? (list (cons 'url "/posts/suelto/")))
    (not (post-entry? (list (cons 'url "/posts/"))))))

(test-equal "post source and public paths support both layouts"
  '("blog/articles/guia.html" "blog/articles/tutorials/guia.html"
    "posts/guia" "posts/tutorials/guia")
  (list (post-source-file #f "guia")
        (post-source-file "tutorials" "guia")
        (post-public-dir #f "guia")
        (post-public-dir "tutorials" "guia")))

(let ((issues (check-text "content/x.org"
                          (document "#+title: T" "contacto: a@b.co"))))
  (test-equal "a leaked address is reported once" 1 (length issues))
  (test-assert "the leaked address is named"
    (if (string-contains (assoc-ref (car issues) 'message) "a@b.co")
      #t #f)))

(test-equal "anchors percent-encode heading text"
  "<h2 id=\"%C2%BFdeno%3F\" tabindex=\"-1\"><a class=\"text-decoration-none\" href=\"#%C2%BFdeno%3F\">§</a> ¿Deno?</h2>"
  (anchor-headings "<h2>¿Deno?</h2>" 2))

(test-equal "promoting a heading keeps earlier markup"
  "<p>intro</p><h1>Sub</h1><h2>Otro</h2>"
  (promote-headings "<p>intro</p><h2>Sub</h2><h2>Otro</h2>"))

(test-equal "tables inherit the closest heading label"
  "<h2>Datos</h2><table aria-label=\"Datos\" class=\"x\">"
  (label-tables "<h2>Datos</h2><table class=\"x\">"))

(test-equal "fix-links rewrites file URLs and hellip"
  "<a href=\"/x\">x</a><img src=\"/img.png\">..."
  (fix-links "<a href=\"file:///x\">x</a><img src=\"file:///img.png\">&hellip;"))

(test-equal "Spanish long date matches Intl es-ES"
  "1 de diciembre de 2025"
  (format-date "2025-12-01"))

(test-equal "json encoding uses guile-json"
  "{\"a\":1,\"tags\":[\"x\",\"y\"]}"
  (json-encode (list (cons 'a 1) (cons 'tags (vector "x" "y")))))

(test-equal "site json escapes script-closing brackets"
  "\"\\u003c/script>\""
  (json-string "</script>"))

(test-equal "Spanish short date matches Intl es-ES"
  "jue, 30 de jul de 2026"
  (short-date "2026-07-30"))

(test-assert "skip dirs match only complete names"
  (and (skip-dir? ".opencode") (not (skip-dir? "Xopencode"))))

(test-equal "parseDebtComment - simple reason only"
  '((reason . "just a simple reason")
    (ceiling . #f)
    (upgrade . #f)
    (has-trigger . #f))
  (parse-debt-comment "just a simple reason"))

(test-equal "parseDebtComment - with ceiling"
  '((reason . "Add caching.")
    (ceiling . "1000 items")
    (upgrade . #f)
    (has-trigger . #f))
  (parse-debt-comment "Add caching. ceiling: 1000 items"))

(test-equal "parseDebtComment - with upgrade"
  '((reason . "Global lock inefficient.")
    (ceiling . #f)
    (upgrade . "per-account locking")
    (has-trigger . #t))
  (parse-debt-comment "Global lock inefficient. upgrade: per-account locking"))

(test-equal "parseDebtComment - with both ceiling and upgrade"
  '((reason . "Naive O(n²) scan.")
    (ceiling . "10k items")
    (upgrade . "optimize when dataset grows")
    (has-trigger . #t))
  (parse-debt-comment
   "Naive O(n²) scan. ceiling: 10k items. upgrade: optimize when dataset grows"))

(test-equal "parseDebtComment - empty upgrade means no trigger"
  #f
  (assoc-ref (parse-debt-comment "Something. upgrade: ") 'has-trigger))

(test-equal "parseDebtComment - case-insensitive keys"
  '((reason . "Temp fix.")
    (ceiling . "5")
    (upgrade . "refactor later")
    (has-trigger . #t))
  (parse-debt-comment "Temp fix. CEILING: 5. UPGRADE: refactor later"))

(test-equal "parseDebtComment - whitespace handling"
  '((reason . "Reason  .")
    (ceiling . "spaces")
    (upgrade . "also spaces")
    (has-trigger . #t))
  (parse-debt-comment
   "  Reason  .  ceiling:  spaces  .  upgrade:  also spaces  "))

(let ((runner (test-runner-current)))
  (test-end "nyc")
  (exit (if (zero? (test-runner-fail-count runner)) 0 1)))
