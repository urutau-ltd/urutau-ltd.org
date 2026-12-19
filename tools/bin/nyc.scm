#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; nyc.scm --- content management for the Org sources -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Usage: nyc.scm [--root DIR] [--dry-run] [--yes] [--verbose] COMMAND ...
;;; Commands: add, rm, doctor, list, info, draft, publish.

(use-modules (ice-9 format)
             (ice-9 match)
             (ice-9 textual-ports)
             (nyc)
             (srfi srfi-1)
             (srfi srfi-11)
             (srfi srfi-13)
             (srfi srfi-19))

;;; ------------------------------------------------------------------- util

(define (say . parts) (for-each display parts) (newline))

(define (warn . parts) (for-each display parts) (newline (current-error-port)))

(define (die message)
  (format (current-error-port) "nyc: ~a~%" message)
  (exit 2))

(define (basename path)
  (let ((at (string-rindex path #\/)))
    (if at (substring path (+ at 1)) path)))

(define (dirname path)
  (let ((at (string-rindex path #\/)))
    (if at (substring path 0 at) ".")))

(define (join-segments parts)
  (string-join (filter (lambda (part) (not (string-null? part))) parts) "/"))

(define (mkdir-p path)
  (unless (file-exists? path)
    (begin (mkdir-p (dirname path)) (mkdir path))))

(define (split-comma value)
  (filter (lambda (v) (not (string-null? v)))
          (map string-trim-both (string-split value #\,))))

(define (split-slash value)
  (split-comma (string-map (lambda (c) (if (char=? c #\/) #\, c)) value)))

(define (confirm? opts prompt)
  (cond [(assoc-ref opts 'dry-run) #t]
        [(assoc-ref opts 'yes) #t]
        [else
          (format (current-error-port) "~a [y/N] " prompt)
          (let ((answer (read-line)))
            (and answer (member (string-downcase (string-trim answer))
                                '("y" "yes") string=?)))]))

(define* (resolve opts path)
  "Return (values full relative), refusing paths outside the root."
  (let* ((root (assoc-ref opts 'root))
         (raw (if (absolute-file-name? path) (substring path 1) path))
         (rel (if (string-prefix? "./" raw) (substring raw 2) raw))
         (parts (string-split rel #\/)))
    (when (any (lambda (part) (string=? part "..")) parts)
      (die (format #f "Path '~a' escapes the root." path)))
    (values (string-append root "/" rel) rel)))

;;; --------------------------------------------------------------- options

(define (parse-global args)
  (let loop ((rest args) (opts '((root . ".") (dry-run . #f) (yes . #f)
                                 (verbose . #f))))
    (match rest
      [() (values opts #f '())]
      [("--" . more) (loop more opts)]
      [("--root" value . more)
       (loop more (acons 'root (string-trim-right value #\/) opts))]
      [("-r" value . more)
       (loop more (acons 'root (string-trim-right value #\/) opts))]
      [("--dry-run" . more) (loop more (acons 'dry-run #t opts))]
      [("-d" . more) (loop more (acons 'dry-run #t opts))]
      [("--yes" . more) (loop more (acons 'yes #t opts))]
      [("-y" . more) (loop more (acons 'yes #t opts))]
      [("--verbose" . more) (loop more (acons 'verbose #t opts))]
      [("-v" . more) (loop more (acons 'verbose #t opts))]
      [("--help" . more)
       (values opts 'help more)]
      [("-h" . more) (values opts 'help more)]
      [("--version" . more) (values opts 'version more)]
      [(command . more) (values opts command more)])))

(define (log opts . parts)
  (when (assoc-ref opts 'verbose) (apply say parts)))

;;; -------------------------------------------------------------- commands

(define* (cmd-add opts args)
  (let loop ((rest args)
             (type #f) (title #f) (description #f) (date #f)
             (author #f) (slug #f) (tags '()) (draft #t) (section #f)
             (positional '()))
    (match rest
      [()
       (let* ((type (or type (and (pair? positional) (car positional)) "post"))
              (title (or title
                       (if (and type (pair? positional)
                             (equal? type (car positional)))
                         (string-join (cdr positional) " ")
                         (string-join positional " "))))
              (slug (or slug (slugify (or title ""))))
              (date (or date (today)))
              (author (or author default-author))
              (description (or description default-description))
              (section-parts (if section (split-slash section) '()))
              (base (if (equal? type "page")
                      "content"
                      "content/blog/articles"))
              (dir (join-segments (append (list base) section-parts)))
              (rel (join-segments (list dir (string-append slug ".org")))))
         (unless (member type '("post" "page") string=?)
           (die (format #f "Unknown content type '~a'." type)))
         (when (or (not title) (string-null? title))
           (die "Missing title for add."))
         (when (string-null? slug) (die "Unable to derive slug."))
         (let-values (((full rel) (resolve opts rel)))
           (when (protected-path? rel)
             (die (format #f "Path '~a' is protected." rel)))
           (when (file-exists? full)
             (die (format #f "File already exists at '~a'." rel)))
           (let ((text
                  (string-append
                   (string-join
                    (append
                     (list (format #f "#+title: ~a" title)
                           (format #f "#+description: ~a" description)
                           (format #f "#+date: ~a" date)
                           (format #f "#+author: ~a" author))
                     (if (pair? tags)
                       (list (format #f "#+keywords: ~a"
                                     (string-join tags ", ")))
                       '())
                     (list (format #f "#+draft: ~a"
                                   (if draft "true" "false"))))
                    "\n")
                   (format #f "~%~%* ~a~%" title))))
             (if (assoc-ref opts 'dry-run)
               (begin
                 (say "Dry-Run: Would create '" rel "'.")
                 (display text))
               (begin
                 (mkdir-p (dirname full))
                 (let ((dir (dirname full)))
                   (unless (file-exists? dir) (mkdir-p dir))
                   (write-file full text))
                 (say "Created '" rel "'."))))))]
      [("--type" value . more) (loop more value title description date author
                                     slug tags draft section positional)]
      [("-t" value . more) (loop more value title description date author
                                 slug tags draft section positional)]
      [("--title" value . more) (loop more type value description date author
                                      slug tags draft section positional)]
      [("-T" value . more) (loop more type value description date author
                                 slug tags draft section positional)]
      [("--description" value . more)
       (loop more type title value date author slug tags draft section
             positional)]
      [("--desc" value . more)
       (loop more type title value date author slug tags draft section
             positional)]
      [("--date" value . more) (loop more type title description value author
                                     slug tags draft section positional)]
      [("--author" value . more) (loop more type title description date value
                                       slug tags draft section positional)]
      [("--slug" value . more) (loop more type title description date author
                                     value tags draft section positional)]
      [("--tag" value . more) (loop more type title description date author
                                    slug (append tags (list value)) draft
                                    section positional)]
      [("--tags" value . more) (loop more type title description date author
                                     slug (append tags (split-comma value))
                                     draft section positional)]
      [("--draft" . more) (loop more type title description date author slug
                                tags #t section positional)]
      [("--no-draft" . more) (loop more type title description date author slug
                                   tags #f section positional)]
      [("--section" value . more) (loop more type title description date author
                                        slug tags draft value positional)]
      [(unknown . more)
       (if (string-prefix? "-" unknown)
         (die (format #f "Invalid option '~a' for add." unknown))
         (loop more type title description date author slug tags draft
               section (append positional (list unknown))))])))

(define (cmd-rm opts args)
  (let loop ((rest args) (permanent #f) (trash #f) (path #f))
    (match rest
      [()
       (unless path (die "Missing path for rm."))
       (let-values (((full rel) (resolve opts path)))
         (unless (file-exists? full)
           (die (format #f "No such file or directory '~a'." rel)))
         (when (protected-path? rel)
           (die (format #f "'~a' is protected and cannot be removed." rel)))
         (cond [(assoc-ref opts 'dry-run)
                (say "Dry-Run: Would remove '" rel "'.")]
               [permanent
                 (when (confirm? opts (format #f "Confirm to permanently delete '~a'?" rel))
                   (begin (delete-file full) (say "Removed '" rel "'.")))]
               [else
                 (when (confirm? opts (format #f "Confirm to move '~a' to trash?" rel))
                   (let ((dir (or trash
                                (string-append (assoc-ref opts 'root)
                                               "/" default-trash)))
                         (stamp (date->string (current-date) "~Y~m~d_~H~M~S")))
                     (mkdir-p dir)
                     (let ((dest (string-append dir "/" (basename rel)
                                                "." stamp)))
                       (rename-file full dest)
                       (say "Moved '" rel "' to trash at '" dest "'."))))]))]
      [("--permanent" . more) (loop more #t trash path)]
      [("--trash-dir" value . more) (loop more permanent value path)]
      [(unknown . more)
       (if (string-prefix? "-" unknown)
         (die (format #f "Invalid option '~a' for rm." unknown))
         (loop more permanent trash unknown))])))

(define (doctor-issues opts)
  (let* ((root (assoc-ref opts 'root))
         (entries (gather-entries root))
         (issues (append-map
                  (lambda (entry)
                    (let ((path (assoc-ref entry 'path)))
                      (check-text path
                                  (read-file
                                   (string-append root "/" path)))))
                  entries)))
    (append issues
            (detect-taxonomy-collisions entries "keywords" tag-url
                                        "tag_collision")
            (detect-taxonomy-collisions entries "author" author-url
                                        "author_collision"))))

(define (cmd-doctor opts args)
  (let loop ((rest args) (json #f))
    (match rest
      [()
       (let ((issues (doctor-issues opts)))
         (if json
           (say (json-encode (list->vector issues)))
           (begin
             (for-each
              (lambda (item)
                (say (string-upcase (assoc-ref item 'level)) " ["
                     (assoc-ref item 'code) "] " (assoc-ref item 'path)
                     ": " (assoc-ref item 'message)))
              issues)
             (let ((errors (count (lambda (i)
                                    (string=? "error"
                                              (assoc-ref i 'level)))
                                  issues)))
               (if (null? issues)
                 (say "Doctor: no problems found.")
                 (say (format #f "Doctor summary: ~a error(s), ~a warning(s)."
                              errors (- (length issues) errors))))
               (exit (if (zero? errors) 0 1))))))]
      [("--json" . more) (loop more #t)]
      [_ (die "Invalid options for doctor.")])))

(define (cmd-list opts args)
  (let loop ((rest args) (type "post") (format* "table") (section #f)
             (limit #f) (drafts #f) (published #f))
    (match rest
      [()
       (let* ((types (if (string=? type "all") '("post" "page") (list type)))
              (found (filter
                      (lambda (entry)
                        (and (member (assoc-ref entry 'type) types string=?)
                          (or (not section)
                            (string-contains (assoc-ref entry 'path)
                                             section))))
                      (gather-entries (assoc-ref opts 'root))))
              (selected (cond [drafts
                                (filter (lambda (e)
                                          (string=? "true" (assoc-ref e 'draft)))
                                        found)]
                              [published
                                (filter (lambda (e)
                                          (not (string=? "true"
                                                         (assoc-ref e 'draft))))
                                        found)]
                              [else found]))
              (ordered (sort selected
                             (lambda (a b)
                               (let ((da (assoc-ref a 'date))
                                     (db (assoc-ref b 'date)))
                                 (if (string=? da db)
                                   (string< (assoc-ref a 'path)
                                            (assoc-ref b 'path))
                                   (string> da db))))))
              (entries (if (and limit (> (length ordered) limit))
                         (take ordered limit)
                         ordered)))
         (if (string=? format* "json")
           (say (json-encode
                 (list->vector
                  (map (lambda (entry)
                         (list (cons 'type (assoc-ref entry 'type))
                               (cons 'status
                                     (if (string=? "true"
                                                   (assoc-ref entry 'draft))
                                       "draft" "published"))
                               (cons 'date (assoc-ref entry 'date))
                               (cons 'title (assoc-ref entry 'title))
                               (cons 'path (assoc-ref entry 'path))))
                       entries))))
           (begin
             (format #t "~8a ~10a ~12a ~40a ~a~%" "TYPE" "STATUS" "DATE"
                     "TITLE" "PATH")
             (for-each
              (lambda (entry)
                (let ((title (assoc-ref entry 'title)))
                  (format #t "~8a ~10a ~12a ~40a ~a~%"
                          (assoc-ref entry 'type)
                          (if (string=? "true" (assoc-ref entry 'draft))
                            "draft" "published")
                          (assoc-ref entry 'date)
                          (if (> (string-length title) 38)
                            (string-append (substring title 0 35) "...")
                            title)
                          (assoc-ref entry 'path))))
              entries))))]
      [("--type" value . more) (loop more value format* section limit drafts published)]
      [("-t" value . more) (loop more value format* section limit drafts published)]
      [("--format" value . more) (loop more type value section limit drafts published)]
      [("--section" value . more) (loop more type format* value limit drafts published)]
      [("--limit" value . more)
       (loop more type format* section (string->number value) drafts
             published)]
      [("--drafts" . more) (loop more type format* section limit #t published)]
      [("--published" . more) (loop more type format* section limit drafts #t)]
      [_ (die "Invalid options for list.")])))

(define (cmd-info opts args)
  (let loop ((rest args) (json #f) (path #f))
    (match rest
      [()
       (unless path (die "Missing path for info."))
       (let-values (((full rel) (resolve opts path)))
         (unless (file-exists? full) (die (format #f "No such file '~a'." rel)))
         (let* ((entry (read-entry full))
                (keys (assoc-ref entry 'keys)))
           (if json
             (say (json-encode
                   (list (cons 'path rel)
                         (cons 'words (assoc-ref entry 'words))
                         (cons 'bytes (assoc-ref entry 'bytes))
                         (cons 'metadata
                               (map (lambda (pair)
                                      (cons (string->symbol (car pair))
                                            (cdr pair)))
                                    keys)))))
             (begin
               (say "Path: " rel)
               (for-each
                (lambda (pair)
                  (say (string-titlecase (car pair)) ": " (cdr pair)))
                keys)
               (say "Words: " (assoc-ref entry 'words))
               (say "Bytes: " (assoc-ref entry 'bytes))))))]
      [("--json" . more) (loop more #t path)]
      [(unknown . more)
       (if (string-prefix? "-" unknown)
         (die (format #f "Invalid option '~a' for info." unknown))
         (loop more json unknown))])))

(define (cmd-set-draft opts args value)
  (let loop ((rest args) (path #f))
    (match rest
      [()
       (unless path (die "Missing path."))
       (let-values (((full rel) (resolve opts path)))
         (unless (file-exists? full) (die (format #f "No such file '~a'." rel)))
         (let* ((text (read-file full))
                (keys (parse-keywords text))
                (current (string-downcase
                          (or (keyword-ref keys "draft") "false")))
                (target (if value "true" "false")))
           (if (string=? current target)
             (say (format #f "'~a' already ~a." rel
                          (if value "draft" "published")))
             (let ((updated (set-keyword
                             (set-keyword text "draft" target)
                             "lastmod" (today))))
               (if (assoc-ref opts 'dry-run)
                 (say "Dry-Run: Would update '" rel "'.")
                 (begin (write-file full updated)
                   (say (format #f "'~a' marked ~a."
                                rel (if value "draft" "published")))))))))]
      [("--json" . more) (loop more path)]
      [(unknown . more)
       (if (string-prefix? "-" unknown)
         (die (format #f "Invalid option."))
         (loop more unknown))])))

;;; ------------------------------------------------------------------- help

(define (show-global-help)
  (for-each
   say
   (list
    "usage: nyc.scm [OPTIONS] COMMAND [ARGS]"
    ""
    "Content manager for the Org sources."
    ""
    "Global options:"
    "  -r, --root DIR    Site root directory (default: .)"
    "  -d, --dry-run     Show changes without writing files"
    "  -y, --yes         Assume yes for confirmation prompts"
    "  -v, --verbose     Print verbose progress messages"
    "  -h, --help        Show this help and exit"
    "      --version     Show version and exit"
    ""
    "Commands:"
    "  add [post|page] TITLE...  Create a new content file"
    "  rm PATH                   Remove a file (move to trash by default)"
    "  doctor                    Check content for errors and warnings"
    "  list                      List content entries"
    "  info PATH                 Show metadata and counts for a file"
    "  draft PATH                Mark a file as a draft"
    "  publish PATH              Mark a file as published"
    ""
    "Run 'nyc.scm COMMAND --help' for command-specific options."))
  (exit 0))

(define (show-command-help name)
  (let ((lines
         (cond
           [(string=? name "add")
            (list
             "usage: nyc.scm [OPTIONS] add [OPTIONS] [TYPE] TITLE..."
             ""
             "Create a new Org content file under content/."
             "TYPE is 'post' (default) or 'page'; it may be the first"
             "positional argument or supplied with --type."
             ""
             "Options:"
             "  -t, --type TYPE         Content type: post or page (default: post)"
             "  -T, --title TITLE       Title (default: joined positional arguments)"
             "      --description TEXT  Description (alias: --desc)"
             "      --date DATE         Date (default: today)"
             "      --author AUTHOR     Author"
             "      --slug SLUG         File name stem (default: slugified title)"
             "      --tag TAG           Add a tag (repeatable)"
             "      --tags LIST         Add comma-separated tags"
             "      --draft             Mark the entry as a draft (default)"
             "      --no-draft          Mark the entry as published"
             "      --section SECTION   Optional path under content/blog/articles/"
             "                          (e.g. essays); omit for /posts/<slug>/"
             "  -h, --help              Show this help and exit")]
           [(string=? name "rm")
            (list
             "usage: nyc.scm [OPTIONS] rm [OPTIONS] PATH"
             ""
             "Remove PATH, moving it to the trash by default."
             ""
             "Options:"
             "      --permanent       Delete permanently instead of moving to trash"
             "      --trash-dir DIR   Trash directory under the root"
             "  -h, --help            Show this help and exit")]
           [(string=? name "doctor")
            (list
             "usage: nyc.scm [OPTIONS] doctor [OPTIONS]"
             ""
             "Check Org content for metadata, e-mail, and taxonomy issues."
             ""
             "Options:"
             "      --json   Print issues as JSON"
             "  -h, --help   Show this help and exit"
             ""
             "Exits 1 when error-level issues are found, 0 otherwise.")]
           [(string=? name "list")
            (list
             "usage: nyc.scm [OPTIONS] list [OPTIONS]"
             ""
             "List content entries sorted by date."
             ""
             "Options:"
             "  -t, --type TYPE    Content type: post, page, or all (default: post)"
             "      --format FMT   Output format: table or json (default: table)"
             "      --section SEC  Only entries whose path contains SEC"
             "      --limit N      Show at most N entries"
             "      --drafts       Show only drafts"
             "      --published    Show only published entries"
             "  -h, --help         Show this help and exit")]
           [(string=? name "info")
            (list
             "usage: nyc.scm [OPTIONS] info [OPTIONS] PATH"
             ""
             "Show metadata, word count, and byte size for PATH."
             ""
             "Options:"
             "      --json   Print metadata as JSON"
             "  -h, --help   Show this help and exit")]
           [(string=? name "draft")
            (list
             "usage: nyc.scm [OPTIONS] draft [OPTIONS] PATH"
             ""
             "Mark PATH as a draft and update its #+lastmod keyword."
             ""
             "Options:"
             "  -h, --help   Show this help and exit")]
           [(string=? name "publish")
            (list
             "usage: nyc.scm [OPTIONS] publish [OPTIONS] PATH"
             ""
             "Mark PATH as published and update its #+lastmod keyword."
             ""
             "Options:"
             "  -h, --help   Show this help and exit")]
           [else #f])))
    (if lines
      (begin
        (for-each say lines)
        (say "")
        (say "Global options: -r/--root DIR, -d/--dry-run, -y/--yes, -v/--verbose")
        (say "Run 'nyc.scm --help' for all options and commands.")
        (exit 0))
      (unknown-command name))))

(define (usage-error)
  (format (current-error-port)
          "usage: nyc.scm [OPTIONS] COMMAND [ARGS]~%Try 'nyc.scm --help' for more information.~%")
  (exit 2))

(define (unknown-command command)
  (format (current-error-port) "nyc: Unknown command '~a'.~%" command)
  (usage-error))

(define (strip-leading-separator args)
  (match args
    [("--" . more) more]
    [other other]))

(define (help-requested? args)
  (let loop ((rest args))
    (match rest
      [() #f]
      [((or "--help" "-h") . _) #t]
      [("--" . _) #f]
      [(_ . more) (loop more)])))

;;; ------------------------------------------------------------------- main

(define (known-command? name)
  (member name '("add" "rm" "doctor" "list" "info" "draft" "publish")
          string=?))

(define (main opts command raw-args)
  (let ((args (strip-leading-separator raw-args)))
    (cond
      [(eq? command #f) (usage-error)]
      [(eq? command 'help) (show-global-help)]
      [(eq? command 'version) (say "nyc 2.0.0")]
      [(not (string? command)) (usage-error)]
      [(string=? command "help")
       (if (null? args)
         (show-global-help)
         (show-command-help (car args)))]
      [(not (known-command? command)) (unknown-command command)]
      [(help-requested? args) (show-command-help command)]
      [(string=? command "add") (cmd-add opts args)]
      [(string=? command "rm") (cmd-rm opts args)]
      [(string=? command "doctor") (cmd-doctor opts args)]
      [(string=? command "list") (cmd-list opts args)]
      [(string=? command "info") (cmd-info opts args)]
      [(string=? command "draft") (cmd-set-draft opts args #t)]
      [else (cmd-set-draft opts args #f)])))

(call-with-values (lambda () (parse-global (cdr (command-line))))
  main)
