#!/usr/bin/env -S guile -s
!#
;;; dev.scm --- inotify development loop for the Org publisher -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Watches content/, tools/, assets/ and site.el through inotify (libc FFI).
;;; A single Org edit republishes only that file; structural changes force a
;;; full export.  An Emacs portable dump in the user cache removes most of the
;;; cold-start cost without running a daemon.

(use-modules (ice-9 format)
             (ice-9 ftw)
             (rnrs bytevectors)
             (srfi srfi-1)
             (srfi srfi-13)
             (system foreign))

;;; ------------------------------------------------------------------ utils

(define (log fmt . args)
  "Print a [dev] line to stdout and flush it."
  (display (string-append "[dev] " (apply format #f fmt args)))
  (newline)
  (force-output))

(define (warn fmt . args)
  "Print a [dev] line to stderr and flush it."
  (display (string-append "[dev] " (apply format #f fmt args))
           (current-error-port))
  (newline (current-error-port))
  (force-output (current-error-port)))

(define (status-ok? status)
  "True when @var{status} reports a zero exit."
  (and status
    (let ((code (status:exit-val status)))
      (and code (zero? code)))))

(define (run-ok? . args)
  "Run @var{args} and return true when the command exits zero."
  (status-ok? (apply system* args)))

;;; --------------------------------------------------------------- Emacs dump

(define (cache-dir)
  "Return the directory that holds the generated Emacs dumps."
  (string-append (or (getenv "XDG_CACHE_HOME")
                   (string-append (getenv "HOME") "/.cache"))
                 "/urutau"))

(define simple-dump-path (string-append (cache-dir) "/site.pdump"))
(define warm-dump-path (string-append (cache-dir) "/site-warm.pdump"))
(define warm-temp-path (string-append (cache-dir) "/site-warm.pdump.tmp"))
(define warm-builder-path (string-append (cache-dir) "/warm-dump.el"))

(define (usable-dump? path)
  "True when @var{path} is a non-empty dump file."
  (and (file-exists? path) (> (stat:size (stat path)) 0)))

(define (build-simple-dump)
  "Build the minimal dump used until the warmed image exists."
  (run-ok? "mkdir" "-p" (cache-dir))
  (log "building preloaded Emacs image")
  (let* ((form (format #f
                       "(progn (require 'ox-publish) (require 'ox-html) \
(require 'org) (delete-all-overlays) (dump-emacs-portable ~s))"
                       simple-dump-path))
         (status (system* "emacs" "-Q" "--batch" "--eval" form))
         (ok? (and (status-ok? status)
                (usable-dump? simple-dump-path))))
    (unless ok?
      (when (file-exists? simple-dump-path) (delete-file simple-dump-path))
      (warn "preloaded image unavailable; using plain Emacs"))
    ok?))

(define (warm-builder-source)
  "Elisp that publishes a dummy Org file and dumps the warmed exporter."
  (let* ((warm-dir (string-append (cache-dir) "/warm"))
         (ts-dir (string-append warm-dir "/ts/"))
         (pub-dir (string-append warm-dir "/pub/"))
         (dummy (string-append warm-dir "/dummy.org"))
         (default-ts (string-append (getenv "HOME") "/.org-timestamps/")))
    (format #f
            ";;; -*- lexical-binding: t -*-
(progn
  (require 'ox-publish)
  (require 'ox-html)
  (require 'org)
  (setq org-publish-timestamp-directory ~s)
  (make-directory ~s t)
  (make-directory ~s t)
  (make-directory ~s t)
  (with-temp-file ~s
    (insert \"#+title: Dummy\\n\\nBody.\\n\"))
  (setq org-publish-project-alist
        (list (list \"warm\"
                    :base-directory ~s
                    :publishing-directory ~s
                    :publishing-function 'org-html-publish-to-html
                    :base-extension \"org\"
                    :recursive nil)))
  (let ((org-publish-use-timestamps-flag nil))
    (org-publish-file ~s (assoc \"warm\" org-publish-project-alist)))
  (setq org-publish-timestamp-directory ~s)
  (setq org-publish-cache nil)
  (mapc (lambda (b) (when (buffer-file-name b) (kill-buffer b)))
        (buffer-list))
  (delete-all-overlays)
  (dump-emacs-portable ~s)
  (rename-file ~s ~s t))"
            ts-dir warm-dir ts-dir pub-dir dummy
            (string-append warm-dir "/") pub-dir dummy default-ts
            warm-temp-path warm-temp-path warm-dump-path)))

(define (write-warm-builder)
  "Write the warmed-image builder into the cache."
  (run-ok? "mkdir" "-p" (cache-dir))
  (call-with-output-file warm-builder-path
                         (lambda (port) (display (warm-builder-source) port)))
  warm-builder-path)

(define (start-warm-dump)
  "Build the warmed image in a detached child, once."
  (cond
    [(usable-dump? warm-dump-path) #t]
    [(file-exists? warm-temp-path)
     (log "fast Emacs image build already in progress")]
    [else
      (write-warm-builder)
      (log "building fast Emacs image in the background (about 40s)")
      (let ((pid (primitive-fork)))
        (if (zero? pid)
          (begin
            (execlp "emacs" "emacs" "-Q" "--batch" "-l" warm-builder-path)
            (primitive-exit 1))
          #f))]))

(define (ensure-dump)
  "Make sure at least one Emacs dump exists."
  (unless (or (usable-dump? warm-dump-path) (usable-dump? simple-dump-path))
    (build-simple-dump)))

(define (current-dump)
  "Prefer the warmed image, then the simple dump."
  (cond
    [(usable-dump? warm-dump-path) warm-dump-path]
    [(usable-dump? simple-dump-path) simple-dump-path]
    [else #f]))

(define (emacs-command)
  "Return the Emacs argv for batch publishing with the best dump."
  (let ((dump (current-dump)))
    (if dump
      (list "emacs" "--batch" "--dump-file" dump "-l" "./site.el")
      (list "emacs" "-Q" "--batch" "-l" "./site.el"))))

(define (run-emacs env)
  "Run Emacs with @var{env}, retrying without a dump when it fails."
  (let loop ((attempt 0))
    (let* ((dump (current-dump))
           (args (append (list "env") env (emacs-command)))
           (status (apply system* args)))
      (if (and dump (not (status-ok? status)) (< attempt 2))
        (begin
          (warn "~a failed; deleting it and retrying" dump)
          (delete-file dump)
          (loop (+ attempt 1)))
        status))))

;;; ---------------------------------------------------------------- publish

(define (post-process drafts?)
  "Run the Deno post-processor with or without drafts."
  (log "post-process")
  (run-ok? "env" (if drafts? "URUTAU_DRAFTS=include" "URUTAU_DRAFTS=exclude")
           "deno" "run" "-P=publish" "tools/publish.ts"))

(define (publish-full drafts?)
  "Force a full Org export and post-process it."
  (log "full export")
  (let* ((env (if drafts?
                (list "URUTAU_DRAFTS=include" "URUTAU_FORCE=1")
                (list "URUTAU_FORCE=1")))
         (status (run-emacs env)))
    (and (status-ok? status) (post-process drafts?))))

(define (publish-files files)
  "Publish the changed Org files, or force full for large bursts."
  (let ((unique (delete-duplicates files string=?)))
    (cond
      [(null? unique) #t]
      [(> (length unique) 5) (publish-full #t)]
      [else
        (log "publish ~a" (string-join unique " "))
        (let ((status
               (run-emacs
                (list (string-append "URUTAU_FILES="
                                     (string-join unique ":"))
                      "URUTAU_DRAFTS=include"
                      "URUTAU_SKIP_ASSETS=1"))))
          (and (status-ok? status) (post-process #t)))])))

(define (rebuild-assets)
  "Rebuild Vite and LibreJS, then copy the static assets."
  (log "rebuilding client assets")
  (when (run-ok? "deno" "task" "build") (run-ok? "deno" "task" "labels"))
  (run-emacs (list "URUTAU_DRAFTS=include")))

;;; --------------------------------------------------------------- inotify

(define libc (dynamic-link))
(define (c-func name ret args)
  "Resolve @var{name} in libc with the given FFI signature."
  (pointer->procedure ret (dynamic-func name libc) args))

(define inotify-init (c-func "inotify_init1" int (list int)))
(define inotify-add (c-func "inotify_add_watch" int (list int '* unsigned-int)))
(define read-fd (c-func "read" long (list int '* size_t)))
(define free-ptr (c-func "free" void (list '*)))

(define in-nonblock #x800)
(define in-close-write #x8)
(define in-moved-from #x40)
(define in-moved-to #x80)
(define in-create #x100)
(define in-delete #x200)
(define in-delete-self #x400)
(define in-move-self #x800)
(define in-isdir #x40000000)
(define watch-mask (logior in-close-write in-moved-from in-moved-to
                           in-create in-delete in-delete-self in-move-self))

(define inotify-fd (inotify-init in-nonblock))
(define watches (make-hash-table))

(define (add-watch path)
  "Watch @var{path} and remember its watch descriptor."
  (let* ((path-pointer (string->pointer path))
         (wd (inotify-add inotify-fd path-pointer watch-mask)))
    (free-ptr path-pointer)
    (if (>= wd 0)
      (begin (hash-set! watches wd path) wd)
      (begin (warn "cannot watch ~a" path) #f))))

(define (walk path)
  "Watch every directory below @var{path}."
  (catch #t
         (lambda ()
           (let ((st (lstat path)))
             (when (eq? (stat:type st) 'directory)
               (add-watch path)
               (for-each
                (lambda (entry)
                  (unless (member entry '("." ".."))
                    (let ((child (string-append path "/" entry)))
                      (when (eq? (stat:type (lstat child)) 'directory)
                        (walk child)))))
                (scandir path)))))
         (lambda args #f)))

(define event-buffer (make-bytevector 65536 0))

(define (read-name bv start len)
  "Decode the NUL-terminated name of one inotify event."
  (let loop ((i 0) (acc '()))
    (if (or (>= i len) (zero? (bytevector-u8-ref bv (+ start i))))
      (utf8->string (u8-list->bytevector (reverse acc)))
      (loop (+ i 1) (cons (bytevector-u8-ref bv (+ start i)) acc)))))

(define (parse-events bytes-read)
  "Turn @var{bytes-read} bytes of event-buffer into (path mask) pairs."
  (let loop ((off 0) (acc '()))
    (if (>= off bytes-read)
      (reverse acc)
      (let* ((wd (bytevector-u32-ref event-buffer off (native-endianness)))
             (mask (bytevector-u32-ref event-buffer (+ off 4)
                                       (native-endianness)))
             (len (bytevector-u32-ref event-buffer (+ off 12)
                                      (native-endianness)))
             (name (if (> len 0)
                     (read-name event-buffer (+ off 16) len)
                     ""))
             (base (hash-ref watches wd ""))
             (path (if (string-null? name)
                     base
                     (string-append base "/" name))))
        (loop (+ off 16 len) (cons (list path mask) acc))))))

(define (read-events)
  "Drain every pending inotify event."
  (let loop ((acc '()))
    (let ((bytes-read
           (read-fd inotify-fd (bytevector->pointer event-buffer) 65536)))
      (if (<= bytes-read 0)
        (reverse acc)
        (loop (append (parse-events bytes-read) acc))))))

;;; -------------------------------------------------------------- dispatch

(define (org-path? path)
  "True for an Org source below content/."
  (and (string-prefix? "content/" path) (string-suffix? ".org" path)))

(define (structural? path mask)
  "True when an event needs a full export."
  (or (string-null? path)
    (string=? path "site.el")
    (not (zero? (logand mask in-isdir)))
    (not (zero? (logand mask (logior in-create in-delete
                                     in-moved-from in-moved-to))))))

(define (handle-events events)
  "Coalesce one event batch into a publish action."
  (let loop ((rest events) (full? #f) (orgs '()) (tools? #f) (assets? #f))
    (if (null? rest)
      (begin
        (when full?
          (publish-full #t)
          (add-watch "site.el"))
        (unless full?
          (cond
            [(pair? orgs) (publish-files orgs)]
            [tools? (post-process #t)]))
        (when assets? (rebuild-assets)))
      (let* ((event (car rest))
             (path (car event))
             (mask (cadr event)))
        (when (and (not (zero? (logand mask in-isdir)))
                (not (zero? (logand mask in-create))))
          (walk path))
        (cond
          [(structural? path mask)
           (loop (cdr rest) #t orgs tools? assets?)]
          [(org-path? path)
           (loop (cdr rest) full? (cons path orgs) tools? assets?)]
          [(string-prefix? "tools/" path)
           (loop (cdr rest) full? orgs #t assets?)]
          [(string-prefix? "assets/" path)
           (loop (cdr rest) full? orgs tools? #t)]
          [else
            (loop (cdr rest) full? orgs tools? assets?)])))))

;;; ----------------------------------------------------------------- serve

(define server-pid #f)
(define stop? #f)

(define (stop-server)
  "Terminate the Deno server child, if any."
  (when server-pid
    (catch #t (lambda () (kill server-pid SIGTERM)) (lambda args #f))
    (set! server-pid #f)))

(define (on-signal _signal)
  "Record a termination request; the main loop cleans up."
  (set! stop? #t))

(sigaction SIGINT on-signal)
(sigaction SIGTERM on-signal)

(define (start-server)
  "Fork the Deno server, replacing the child with deno."
  (let ((pid (primitive-fork)))
    (if (zero? pid)
      (begin
        (setenv "URUTAU_DEV" "1")
        (execlp "deno" "deno" "task" "serve")
        (primitive-exit 1))
      (set! server-pid pid))))

;;; ------------------------------------------------------------------ main

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define args (cdr (command-line)))
(define serve? (not (member "--no-serve" args)))
(define publish-only? (if (member "--publish" args) #t #f))
(define drafts? (if (member "--no-drafts" args) #f #t))

(ensure-dump)
(when publish-only?
  (primitive-exit (if (publish-full drafts?) 0 1)))

(unless (usable-dump? warm-dump-path)
  (start-warm-dump))

(walk "content")
(walk "tools")
(walk "assets")
(add-watch "site.el")
(log "watching content/, tools/, assets/, site.el")
(when serve?
  (log "serving public/ on http://127.0.0.1:8000/")
  (start-server))

(let loop ()
  (when stop?
    (stop-server)
    (primitive-exit 0))
  (let ((events (read-events)))
    (if (null? events)
      (begin (usleep 50000) (loop))
      (begin
        (usleep 80000)
        (handle-events (append events (read-events)))
        (loop)))))
;;; dev.scm ends here.
