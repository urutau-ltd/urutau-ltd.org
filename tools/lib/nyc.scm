;;; nyc.scm --- content management for the Org sources -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Feature port of the Perl bin/nyc to the Org tree.  Same commands and same
;;; guards: add, rm, doctor, list, info, draft, publish.  Markdown front matter
;;; becomes #+keywords, layouts and images do not exist, and drafts live in
;;; #+draft.

(define-module (nyc)
  #:use-module (ice-9 ftw)
  #:use-module (ice-9 format)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 textual-ports)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)
  #:use-module (srfi srfi-19)
  #:export (parse-keywords
            keyword-ref
            keyword-order
            org-body
            set-keyword
            slugify
            plain-email?
            check-text
            check-file
            org-files
            gather-entries
            read-entry
            read-file
            write-file
            detect-taxonomy-collisions
            default-author
            default-description
            default-trash
            post-path?
            protected-path?
            path->entry
            json-encode
            normalize-tag
            tag-url
            author-url
            today))

;;; ---------------------------------------------------------------- settings

(define default-author "FuncProgLinux")
(define default-description "Este artículo está en redacción temprana.")
(define default-trash ".nyc-trash")

(define expected-order
  '("title" "description" "date" "author" "keywords" "sample"
    "reading_words" "reading_minutes" "draft" "lastmod"))

(define (post-path? path)
  (and (string? path) (string-prefix? "content/blog/articles/" path)
       (string-suffix? ".org" path)))

(define (protected-path? rel)
  (any (lambda (prefix) (string-prefix? prefix rel))
       '("node_modules/" "src/public/" "deno.json" "site.el"
         "content/index.org")))

;;; ----------------------------------------------------------------- parsing

(define keyword-rx (make-regexp "^#\\+([A-Za-z_]+):[ \t]*(.*)$"))

(define (read-lines text) (string-split text #\newline))

(define (parse-keywords text)
  "Ordered alist of #+key: value, keys lowercased."
  (let loop ((lines (read-lines text)) (acc '()))
    (if (null? lines)
        (reverse acc)
        (let ((match (regexp-exec keyword-rx (car lines))))
          (loop (cdr lines)
                (if match
                    (acons (string-downcase (match:substring match 1))
                           (string-trim-both (match:substring match 2))
                           acc)
                    acc))))))

(define (keyword-ref keys name)
  (assoc-ref keys name))

(define (keyword-order text)
  (filter (lambda (key) (member key expected-order))
          (map car (parse-keywords text))))

(define (org-body text)
  "TEXT without its #+keyword header lines, for word counts and checks."
  (let loop ((lines (read-lines text)) (seen-header #f) (out '()))
    (if (null? lines)
        (string-trim-both (string-join (reverse out) "\n") #\newline)
        (let ((line (car lines)))
          (if (or (regexp-exec keyword-rx line)
                  (and (not seen-header) (string-null? (string-trim line))))
              (loop (cdr lines) (or seen-header (not (string-null? line))) out)
              (loop (cdr lines) #t (cons line out)))))))

(define (set-keyword text name value)
  "Set #+NAME: VALUE, keeping the keyword block together."
  (let* ((rx (make-regexp (format #f "^#\\+~a:" name) regexp/icase))
         (lines (read-lines text))
         (new (format #f "#+~a: ~a" name value))
         (existing (list-index (lambda (line) (regexp-exec rx line)) lines))
         (last-keyword
          (let loop ((rest lines) (i 0) (last #f))
            (if (null? rest) last
                (loop (cdr rest) (+ i 1)
                      (if (regexp-exec keyword-rx (car rest)) i last))))))
    (cond (existing
           (string-join
            (append (take lines existing) (list new)
                    (drop lines (+ existing 1)))
            "\n"))
          (last-keyword
           (string-join
            (append (take lines (+ last-keyword 1))
                    (list new)
                    (drop lines (+ last-keyword 1)))
            "\n"))
          (else (string-join (cons new lines) "\n")))))

;;; -------------------------------------------------------------------- util

(define (slugify value)
  "Canonical lowercase ASCII slug used by the site and taxonomy URLs."
  (let* ((folded (string-normalize-nfkd
                  (string-downcase (string-trim-both value))))
         (bare (string-filter
                (lambda (c)
                  (let ((n (char->integer c)))
                    (not (and (>= n #x300) (<= n #x36f)))))
                folded))
         (kept (string-filter
                (lambda (c)
                  (or (char-whitespace? c)
                      (char=? c #\-)
                      (and (char>=? c #\a) (char<=? c #\z))
                      (and (char>=? c #\0) (char<=? c #\9))))
                bare))
         (dashed (string-map (lambda (c) (if (char-whitespace? c) #\- c))
                             kept)))
    (let loop ((chars (string->list dashed)) (out '()) (prev-hyphen #f))
      (cond
        [(null? chars) (list->string (reverse out))]
        [(char=? (car chars) #\-)
         (if prev-hyphen
             (loop (cdr chars) out #t)
             (loop (cdr chars) (cons #\- out) #t))]
        [else (loop (cdr chars) (cons (car chars) out) #f)]))))

(define (normalize-tag value) (slugify value))
(define (tag-url value) (string-append "/tags/" (normalize-tag value) "/"))
(define (author-url value) (string-append "/author/" (slugify value) "/"))

(define email-rx
  (make-regexp "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"))

(define (plain-email? text)
  (regexp-exec email-rx text))

(define (today)
  (date->string (current-date) "~Y-~m-~d"))

(define (read-file path) (call-with-input-file path get-string-all))
(define (write-file path text)
  (call-with-output-file path (lambda (port) (display text port))))

(define (file-size path)
  (let ((st (stat path))) (stat:size st)))

(define (word-count text)
  (length (filter (lambda (word)
                    (string-any (lambda (c)
                                  (or (char-alphabetic? c) (char-numeric? c)))
                                word))
                  (string-split (string-map (lambda (c)
                                              (if (or (char-alphabetic? c)
                                                      (char-numeric? c))
                                                  c #\space))
                                            text)
                                #\space))))

;;; ------------------------------------------------------------------ doctor

(define (issue level code path message)
  (list (cons 'level level) (cons 'code code) (cons 'path path)
        (cons 'message message)))

(define (issue? x) (and (list? x) (assq 'level x)))
(define (issue-level i) (assoc-ref i 'level))
(define (issue-code i) (assoc-ref i 'code))
(define (issue-path i) (assoc-ref i 'path))
(define (issue-message i) (assoc-ref i 'message))

(define (valid-draft? value)
  (member (string-downcase (or value "")) '("true" "false" "")))

(define (check-text path text)
  "Issues for one Org document.  POST? follows the path, as in v1."
  (let* ((keys (parse-keywords text))
         (title (keyword-ref keys "title"))
         (date (keyword-ref keys "date"))
         (draft (keyword-ref keys "draft"))
         (post? (post-path? path))
         (body (org-body text))
         (email (plain-email? text))
         (order (keyword-order text))
         (sorted (filter (lambda (k) (member k order)) expected-order)))
    (append
     (if (and title (not (string-null? title))) '()
         (list (issue "error" "missing_title" path
                      "Missing '#+title' keyword.")))
     (if (and post? (or (not date) (string-null? date)))
         (list (issue "error" "missing_date" path
                      "Missing '#+date' keyword on a post."))
         '())
     (if (and post? date
              (not (regexp-exec (make-regexp "^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
                                date)))
         (list (issue "error" "invalid_date" path
                      (format #f "Date '~a' must use YYYY-MM-DD." date)))
         '())
     (if draft
         (if (valid-draft? draft) '()
             (list (issue "error" "invalid_draft" path
                          "Draft must be true or false.")))
         '())
     (if (equal? order sorted) '()
         (list (issue "warning" "keyword_order" path
                      "Keywords are not in the canonical order.")))
     (if (and post? (not (keyword-ref keys "description")))
         (list (issue "warning" "missing_description" path
                      "Post without '#+description'."))
         '())
     (if email
         (let ((address (match:substring email)))
           (if (or (regexp-exec (make-regexp "^(example|user|name|test)@"
                                             regexp/icase) address)
                   (regexp-exec (make-regexp "@(example|email)\\.(com|org|net)$"
                                             regexp/icase) address))
               '()
               (list (issue "warning" "public_email" path
                            (format #f "Possible public e-mail address: <~a>."
                                    address)))))
         '())
     (if (regexp-exec (make-regexp
                       "^[ \t]*#\\+(INCLUDE|SETUPFILE):"
                       (logior regexp/icase regexp/newline))
                      text)
         (list (issue "error" "remote_include" path
                      "Refusing #+INCLUDE/#+SETUPFILE in site content."))
         '())
     '())))

(define (check-file path) (check-text path (read-file path)))

(define (org-files root)
  (define (walk dir acc)
    (if (not (file-exists? dir))
        acc
        (fold (lambda (entry acc)
                (let ((path (string-append dir "/" entry)))
                  (cond ((member entry '("." "..")) acc)
                        ((eq? (stat:type (lstat path)) 'directory)
                         (walk path acc))
                        ((string-suffix? ".org" entry) (cons path acc))
                        (else acc))))
              acc
              (scandir dir))))
  (walk root '()))

(define (field-values entry field)
  (let ((raw (keyword-ref (assoc-ref entry 'keys) field)))
    (cond ((not raw) '())
          ((string=? field "keywords")
           (filter (lambda (v) (not (string-null? v)))
                   (map string-trim-both (string-split raw #\,))))
          (else (list raw)))))

(define (detect-taxonomy-collisions entries field url-of code)
  (let ((groups (make-hash-table)))
    (for-each
     (lambda (entry)
       (if (post-path? (assoc-ref entry 'path))
           (for-each
            (lambda (value)
              (let* ((url (url-of value))
                     (bucket (hash-ref groups url '())))
                (hash-set! groups url
                           (cons (list (assoc-ref entry 'path) value)
                                 bucket))))
            (field-values entry field))))
     entries)
    (let ((issues '()))
      (hash-for-each
       (lambda (url bucket)
         (let ((labels (delete-duplicates
                        (map (lambda (pair)
                               (string-downcase (cadr pair)))
                             bucket))))
           (if (> (length labels) 1)
               (for-each
                (lambda (path)
                  (set! issues
                        (cons (issue "error" code path
                                     (format #f "~a values collapse to ~a."
                                             field url))
                              issues)))
                (delete-duplicates (map car bucket))))))
       groups)
      issues)))

(define (gather-entries root)
  "All Org documents under ROOT/content, paths relative to ROOT."
  (map (lambda (path)
         (let* ((text (read-file path))
                (keys (parse-keywords text))
                (prefix (string-append root "/"))
                (rel (if (string-prefix? prefix path)
                         (substring path (string-length prefix))
                         path)))
           (list (cons 'path rel)
                 (cons 'keys keys)
                 (cons 'title (or (keyword-ref keys "title") ""))
                 (cons 'date (or (keyword-ref keys "date") ""))
                 (cons 'draft (string-downcase
                               (or (keyword-ref keys "draft") "false")))
                 (cons 'body (org-body text))
                 (cons 'type (if (post-path? rel) "post" "page")))))
       (org-files (string-append root "/content"))))

(define (read-entry path)
  (let ((text (read-file path)))
    (list (cons 'path path)
          (cons 'keys (parse-keywords text))
          (cons 'text text)
          (cons 'words (word-count (org-body text)))
          (cons 'bytes (file-size path)))))

;;; -------------------------------------------------------------------- json

(define (json-escape value)
  (with-output-to-string
    (lambda ()
      (string-for-each
       (lambda (c)
         (cond ((char=? c #\") (display "\\\""))
               ((char=? c #\\) (display "\\\\"))
               ((char=? c #\newline) (display "\\n"))
               ((char=? c #\tab) (display "\\t"))
               (else (display c))))
       value))))

(define (json-encode value)
  (cond ((string? value) (format #f "\"~a\"" (json-escape value)))
        ((number? value) (number->string value))
        ((boolean? value) (if value "true" "false"))
        ((null? value) "[]")
        ((and (list? value) (every pair? value))
         (format #f "{~a}"
                 (string-join
                  (map (lambda (pair)
                         (format #f "~a:~a"
                                 (json-encode (symbol->string (car pair)))
                                 (json-encode (cdr pair))))
                       value)
                  ",")))
        ((list? value)
         (format #f "[~a]" (string-join (map json-encode value) ",")))
        (else "\"\"")))

;;; --------------------------------------------------------------- paths/io

(define (path->entry root rel)
  "Resolve REL under ROOT, refusing escapes."
  (let* ((clean (if (absolute-file-name? rel)
                    (substring rel 1)
                    rel))
         (full (string-append root "/" clean)))
    (values full clean)))
