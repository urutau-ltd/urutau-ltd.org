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
             (ice-9 textual-ports)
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

(define dev-log ".cache/dev.log")
(define reload-marker "public/.urutau-reload")

(define (touch-reload-marker)
  "Touch the marker watched by server.js after a publish finishes."
  (catch #t
         (lambda ()
           (call-with-output-file reload-marker
                                  (lambda (port)
                                    (display (current-time) port)
                                    (newline port))))
         (lambda _ #t)))

(define (ensure-dev-cache)
  (unless (file-exists? ".cache")
    (catch #t (lambda () (mkdir ".cache")) (lambda _ #t))))

(define (show-log)
  "Print the captured command output after a failure."
  (when (file-exists? dev-log)
    (call-with-input-file dev-log
                          (lambda (port)
                            (let ((text (get-string-all port)))
                              (unless (string-null? text)
                                (display text (current-error-port))
                                (force-output (current-error-port))))))))

(define (run-status args)
  "Run ARGS with stdout and stderr captured to .cache/dev.log."
  (ensure-dev-cache)
  (apply system* "sh" "-c"
         "exec \"$@\" >.cache/dev.log 2>&1" "sh" args))

(define (run-ok? . args)
  "Run @var{args}; show the captured output only when the command fails."
  (let ((status (run-status args)))
    (if (status-ok? status)
      #t
      (begin
        (warn "command failed: ~a" (string-join args " "))
        (show-log)
        #f))))

;;; --------------------------------------------------------------- Emacs dump

(define (home-dir)
  "Return HOME or fail with a clear message."
  (or (getenv "HOME") (error "HOME is not set")))

(define (cache-dir)
  "Return the directory that holds the generated Emacs dumps."
  (string-append (or (getenv "XDG_CACHE_HOME")
                   (string-append (home-dir) "/.cache"))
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
         (status (run-status (list "emacs" "-Q" "--batch" "--eval" form)))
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
         (default-ts (string-append (home-dir) "/.org-timestamps/")))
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
                         (lambda (port)
                           (set-port-encoding! port "UTF-8")
                           (display (warm-builder-source) port)))
  warm-builder-path)

(define (stale-warm-temp?)
  "True when a previous warmed-image build was abandoned."
  (and (file-exists? warm-temp-path)
    (> (- (car (current-time))
          (stat:mtime (stat warm-temp-path)))
       120)))

(define (start-warm-dump)
  "Build the warmed image in a detached child, once."
  (when (stale-warm-temp?)
    (delete-file warm-temp-path))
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
          (set! builder-pid pid)))]))

(define (dump-loads? path)
  "True when Emacs can load @var{path} as a dump file."
  (run-ok? "emacs" "--batch" "--dump-file" path "--eval" "(progn)"))

(define (ensure-dump)
  "Make sure at least one usable Emacs dump exists."
  (when (and (usable-dump? warm-dump-path)
          (not (dump-loads? warm-dump-path)))
    (warn "discarding unreadable warmed image")
    (delete-file warm-dump-path))
  (when (and (usable-dump? simple-dump-path)
          (not (dump-loads? simple-dump-path)))
    (warn "discarding unreadable preloaded image")
    (delete-file simple-dump-path))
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
  "Run Emacs with @var{env}; show its log only on failure."
  (let ((status (run-status (append (list "env") env (emacs-command)))))
    (unless (status-ok? status) (show-log))
    status))

;;; ---------------------------------------------------------------- publish

(define (post-process drafts?)
  "Run the merged Guile SSG: chrome, generated pages, feeds and search."
  (log "post-process")
  (let ((env (if drafts? "URUTAU_DRAFTS=include" "URUTAU_DRAFTS=exclude")))
    (run-ok? "env" env "guile" "-L" "tools/lib" "tools/guile-publish.scm")))

(define (publish-full drafts?)
  "Force a full Org export and post-process it."
  (log "full export")
  (let* ((env (if drafts?
                (list "URUTAU_DRAFTS=include" "URUTAU_FORCE=1")
                (list "URUTAU_DRAFTS=exclude" "URUTAU_FORCE=1")))
         (status (run-emacs env)))
    (and (status-ok? status) (post-process drafts?))))

(define (publish-files files)
  "Publish the changed Org files, or force full for large bursts."
  (let ((unique (delete-duplicates files string=?)))
    (cond
      [(null? unique) #t]
      [(> (length unique) 5) (publish-full #t)]
      [else
        (log "publish ~s" unique)
        (let ((status
               (run-emacs
                (list (string-append "URUTAU_FILES="
                                     (string-join unique "\n"))
                      "URUTAU_DRAFTS=include"
                      "URUTAU_SKIP_ASSETS=1"))))
          (and (status-ok? status) (post-process #t)))])))

(define (rebuild-assets)
  "Rebuild Vite and LibreJS, then copy the static assets."
  (log "rebuilding client assets")
  (let ((ok? (run-ok? "deno" "task" "build")))
    (when ok?
      (unless (run-ok? "deno" "task" "labels")
        (set! ok? #f)))
    (unless (status-ok? (run-emacs (list "URUTAU_DRAFTS=include")))
      (set! ok? #f))
    ok?))

;;; --------------------------------------------------------------- inotify

(define libc (dynamic-link))
(define (c-func name ret args)
  "Resolve @var{name} in libc with the given FFI signature."
  (pointer->procedure ret (dynamic-func name libc) args))

(define inotify-init (c-func "inotify_init1" int (list int)))
(define inotify-add (c-func "inotify_add_watch" int (list int '* unsigned-int)))
(define read-fd (c-func "read" long (list int '* size_t)))

(define in-nonblock #x800)
(define in-cloexec #x80000)
(define in-close-write #x8)
(define in-moved-from #x40)
(define in-moved-to #x80)
(define in-create #x100)
(define in-delete #x200)
(define in-ignored #x8000)
(define in-q-overflow #x4000)
(define in-dont-follow #x02000000)
(define in-delete-self #x400)
(define in-move-self #x800)
(define in-isdir #x40000000)
(define watch-mask (logior in-close-write in-moved-from in-moved-to
                           in-create in-delete in-delete-self in-move-self
                           in-dont-follow))

(define inotify-fd (inotify-init (logior in-nonblock in-cloexec)))
(when (< inotify-fd 0) (error "inotify_init1 failed"))
(define watches (make-hash-table))

(define (add-watch path)
  "Watch @var{path} and remember its watch descriptor."
  (let* ((path-pointer (string->pointer path "UTF-8"))
         (wd (inotify-add inotify-fd path-pointer watch-mask)))
    (if (>= wd 0)
      (begin (hash-set! watches wd path) wd)
      (begin (warn "cannot watch ~s" path) #f))))

(define site-el-watch? #f)
(define last-site-el-try 0)

(define (watch-site-el)
  "Watch site.el, remembering whether the watch is live."
  (set! site-el-watch? (if (add-watch "site.el") #t #f)))

(define (ensure-site-el-watch)
  "Retry the site.el watch once a second after a rename or delete."
  (unless site-el-watch?
    (let ((now (car (current-time))))
      (when (> (- now last-site-el-try) 1)
        (set! last-site-el-try now)
        (watch-site-el)))))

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
  "Decode the NUL-terminated name of one inotify event.
Invalid UTF-8 becomes a placeholder so the rest of the batch survives."
  (let* ((end (let loop ((i 0))
                (if (or (>= i len) (zero? (bytevector-u8-ref bv (+ start i))))
                  i
                  (loop (+ i 1)))))
         (raw (make-bytevector end 0)))
    (let loop ((i 0))
      (when (< i end)
        (bytevector-u8-set! raw i (bytevector-u8-ref bv (+ start i)))
        (loop (+ i 1))))
    (catch #t
           (lambda () (utf8->string raw))
           (lambda args "<non-utf8>"))))

(define (parse-events bytes-read)
  "Turn @var{bytes-read} bytes of event-buffer into (path mask) pairs."
  (let loop ((off 0) (acc '()))
    (if (>= off bytes-read)
      (reverse acc)
      (if (> (+ off 16) bytes-read)
        (begin (warn "truncated inotify event") (reverse acc))
        (let* ((wd (bytevector-u32-ref event-buffer off (native-endianness)))
               (mask (bytevector-u32-ref event-buffer (+ off 4)
                                         (native-endianness)))
               (len (bytevector-u32-ref event-buffer (+ off 12)
                                        (native-endianness))))
          (if (> (+ off 16 len) bytes-read)
            (begin (warn "truncated inotify event") (reverse acc))
            (let* ((name (if (> len 0)
                           (read-name event-buffer (+ off 16) len)
                           ""))
                   (base (hash-ref watches wd ""))
                   (path (if (string-null? name)
                           base
                           (string-append base "/" name))))
              (unless (zero? (logand mask in-ignored))
                (hash-remove! watches wd))
              (unless (zero? (logand mask in-q-overflow))
                (warn "inotify queue overflow"))
              (loop (+ off 16 len) (cons (list path mask) acc)))))))))

(define (read-events)
  "Drain every pending inotify event."
  (let loop ((acc '()))
    (let ((bytes-read
           (read-fd inotify-fd (bytevector->pointer event-buffer) 65536)))
      (if (<= bytes-read 0)
        acc
        (let ((events
               (catch #t
                      (lambda () (parse-events bytes-read))
                      (lambda args
                        (warn "ignoring malformed inotify event")
                        '()))))
          (loop (append acc events)))))))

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

(define (ignored-path? path)
  "True for editor backup and temporary files."
  (or (string-suffix? "~" path)
    (string-suffix? ".swp" path)
    (string-suffix? ".tmp" path)
    (string-contains path "/.#")
    (string-contains path "/#")))

(define (handle-events events)
  "Coalesce one event batch into a publish action."
  (let loop ((rest events) (full? #f) (orgs '()) (tools? #f) (assets? #f))
    (if (null? rest)
      (let ((ok? #t))
        (when full?
          (unless (publish-full #t)
            (set! ok? #f)
            (warn "full export failed"))
          (watch-site-el))
        (unless full?
          (cond
            [(pair? orgs)
             (unless (publish-files orgs)
               (set! ok? #f)
               (warn "publish of changed files failed"))]
            [tools?
              (unless (post-process #t)
                (set! ok? #f)
                (warn "post-process failed"))]))
        (when assets?
          (unless (rebuild-assets)
            (set! ok? #f)
            (warn "asset rebuild failed")))
        (when (and ok? (or full? (pair? orgs) tools? assets?))
          (touch-reload-marker)))
      (let* ((event (car rest))
             (path (car event))
             (mask (cadr event)))
        (if (ignored-path? path)
          (loop (cdr rest) full? orgs tools? assets?)
          (begin
            (when (and (not (zero? (logand mask in-isdir)))
                    (not (zero? (logand mask (logior in-create in-moved-to)))))
              (walk path))
            (when (and (string=? path "site.el")
                    (not (zero? (logand mask (logior in-delete-self
                                                     in-move-self)))))
              (set! site-el-watch? #f))
            (cond
              [(structural? path mask)
               (loop (cdr rest) #t orgs tools?
                     (or assets? (string-prefix? "assets/" path)))]
              [(org-path? path)
               (loop (cdr rest) full? (cons path orgs) tools? assets?)]
              [(string-prefix? "tools/" path)
               (loop (cdr rest) full? orgs #t assets?)]
              [(string-prefix? "assets/" path)
               (loop (cdr rest) full? orgs tools? #t)]
              [else
                (loop (cdr rest) full? orgs tools? assets?)])))))))

;;; ----------------------------------------------------------------- serve

(define server-pid #f)
(define builder-pid #f)
(define stop? #f)

(define (stop-server)
  "Terminate and reap the Deno server child, if any."
  (when server-pid
    (let ((pid server-pid))
      (catch #t (lambda () (kill pid SIGTERM)) (lambda args #f))
      (let loop ((i 0))
        (let ((result (catch #t (lambda () (waitpid pid WNOHANG))
                             (lambda args (cons 0 0)))))
          (cond
            [(not (and (pair? result) (zero? (car result)))) #t]
            [(< i 30) (usleep 100000) (loop (+ i 1))]
            [else
              (catch #t (lambda () (kill pid SIGKILL)) (lambda args #f))
              (catch #t (lambda () (waitpid pid)) (lambda args #f))])))
      (set! server-pid #f))))

(define (check-server)
  "Reap server or warm-builder children that exited on their own."
  (when server-pid
    (let ((result (catch #t (lambda () (waitpid server-pid WNOHANG))
                         (lambda args #f))))
      (when (and (pair? result) (not (zero? (car result))))
        (warn "server exited")
        (when (file-exists? ".cache/dev-server.log")
          (call-with-input-file ".cache/dev-server.log"
                                (lambda (port)
                                  (let ((text (get-string-all port)))
                                    (unless (string-null? text)
                                      (display text (current-error-port))
                                      (force-output (current-error-port)))))))
        (set! server-pid #f))))
  (when builder-pid
    (let ((result (catch #t (lambda () (waitpid builder-pid WNOHANG))
                         (lambda args #f))))
      (when (and (pair? result) (not (zero? (car result))))
        (set! builder-pid #f)))))

(define (on-signal _signal)
  "Record a termination request; the main loop cleans up."
  (set! stop? #t))

(sigaction SIGINT on-signal)
(sigaction SIGTERM on-signal)

(define (start-server)
  "Fork the Deno server, capturing its output for failures."
  (ensure-dev-cache)
  (touch-reload-marker)
  (let ((pid (primitive-fork)))
    (if (zero? pid)
      (begin
        (setenv "URUTAU_DEV" "1")
        (execlp "sh" "sh" "-c"
                "exec deno run -P=serve server.js >.cache/dev-server.log 2>&1")
        (primitive-exit 1))
      (set! server-pid pid))))

;;; ------------------------------------------------------------------ main

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define args (cdr (command-line)))
(define serve? (not (member "--no-serve" args)))
(define publish-only? (if (member "--publish" args) #t #f))
(define dev-mode? (if (member "--dev" args) #t #f))
(define drafts? (if (member "--no-drafts" args) #f #t))

(ensure-dump)
(when publish-only?
  (primitive-exit (if (publish-full drafts?) 0 1)))

(when dev-mode?
  (unless (publish-full #t) (primitive-exit 1))
  (unless (run-ok? "deno" "task" "build") (primitive-exit 1))
  (log "client assets")
  (unless (run-ok? "deno" "task" "labels") (primitive-exit 1))
  (log "jslicense")
  (unless (run-ok? "env" "URUTAU_IGNORE_DRAFTS=1"
                   "deno" "task" "verify")
    (primitive-exit 1))
  (log "validate ok"))

(unless (usable-dump? warm-dump-path)
  (start-warm-dump))

(walk "content")
(walk "tools")
(walk "assets")
(watch-site-el)
(log "watching content/, tools/, assets/, site.el")
(when serve?
  (log "serving public/ on http://~a:~a/"
       (or (getenv "URUTAU_HOST") "127.0.0.1")
       (or (getenv "URUTAU_PORT") "8000"))
  (start-server))

(define (run-loop)
  "Process events until a signal asks the loop to stop."
  (let loop ()
    (when stop?
      (stop-server)
      (primitive-exit 0))
    (check-server)
    (ensure-site-el-watch)
    (let ((events (read-events)))
      (if (null? events)
        (begin (usleep 50000) (loop))
        (begin
          (usleep 80000)
          (handle-events (append events (read-events)))
          (loop))))))

(dynamic-wind
  (lambda () #t)
  run-loop
  stop-server)
;;; dev.scm ends here.
