;;; code-tools.scm --- debt harvester and codebase-search MCP server -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replaces tools/lib/debt_harvester.ts, tools/debt_harvester.ts and
;;; tools/urutau_mcp.ts.  Only ice-9, SRFI, guile-json and the local modules.

(define-module (code-tools)
  #:use-module (ice-9 format)
  #:use-module (ice-9 rdelim)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 textual-ports)
  #:use-module (json)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)
  #:export (parse-debt-comment
            skip-dir?
            harvest-debt
            where-is
            outline
            references-to
            run-mcp-server))

;;; ------------------------------------------------------------------- files

(define skipped-dirs
  '("node_modules" ".git" "output" "public" "vendor" "_cache" ".opencode"))

(define (skip-dir? name)
  (member name skipped-dirs))

(define (directory? path)
  (catch #t
    (lambda () (eq? (stat:type (stat path)) 'directory))
    (lambda _ #f)))

(define (read-file-safe path)
  (catch #t
    (lambda () (call-with-input-file path get-string-all))
    (lambda _ #f)))

(define (walk-files root accept?)
  "Relative paths under ROOT accepted by ACCEPT?, in readdir depth-first order."
  (define (walk rel)
    (let ((dir (if (string-null? rel) root (string-append root "/" rel))))
      (catch #t
        (lambda ()
          (let ((port (opendir dir)))
            (let loop ((acc '()))
              (let ((entry (readdir port)))
                (if (eof-object? entry)
                    (begin (closedir port) (reverse acc))
                    (if (member entry '("." ".."))
                        (loop acc)
                        (let* ((relpath (if (string-null? rel)
                                            entry
                                            (string-append rel "/" entry)))
                               (full (string-append root "/" relpath)))
                          (cond
                            ((skip-dir? entry) (loop acc))
                            ((directory? full)
                             (loop (append (reverse (walk relpath)) acc)))
                            ((accept? relpath)
                             (loop (cons relpath acc)))
                            (else (loop acc))))))))))
        (lambda _ '()))))
  (walk ""))

;;; ------------------------------------------------------------------- debt

(define debt-rx (make-regexp "(#|//)[ \t\r]*DEBT:[ \t\r]*(.+)$" regexp/icase))
(define ceiling-rx (make-regexp "ceiling:[ \t]*([^.]+)" regexp/icase))
(define upgrade-rx (make-regexp "upgrade:[ \t]*([^.]+)" regexp/icase))
(define ceiling-remove-rx
  (make-regexp "ceiling:[ \t]*[^.]+\\.?" regexp/icase))
(define upgrade-remove-rx
  (make-regexp "upgrade:[ \t]*[^.]+\\.?" regexp/icase))

;; DEBT: Make this work for multilined JS/TS Comments (*)

(define (trimmed-match rx text)
  (let ((match (regexp-exec rx text)))
    (if match
        (let ((value (string-trim-both (match:substring match 1))))
          (if (string-null? value) #f value))
        #f)))

(define (remove-first-match text rx)
  (let ((match (regexp-exec rx text)))
    (if match
        (string-append (substring text 0 (match:start match 0))
                       (substring text (match:end match 0)))
        text)))

(define (parse-debt-comment raw-comment)
  "Parse a DEBT comment into an alist with reason, ceiling, upgrade, has-trigger."
  (let* ((upgrade (trimmed-match upgrade-rx raw-comment))
         (ceiling (trimmed-match ceiling-rx raw-comment))
         (reason (string-trim-both
                  (remove-first-match
                   (remove-first-match raw-comment ceiling-remove-rx)
                   upgrade-remove-rx))))
    (list (cons 'reason reason)
          (cons 'ceiling ceiling)
          (cons 'upgrade upgrade)
          (cons 'has-trigger (and upgrade #t)))))

(define (debt-entry rel file-line item)
  (let ((reason (assoc-ref item 'reason))
        (ceiling (assoc-ref item 'ceiling))
        (upgrade (assoc-ref item 'upgrade)))
    (string-append
     "* **" rel ":" (number->string file-line) "** - " reason
     (if ceiling (string-append " | **ceiling:** " ceiling) "")
     (if upgrade (string-append " | **upgrade:** " upgrade) "")
     (if (assoc-ref item 'has-trigger) "" " **[no-trigger]**"))))

(define (scan-debt-lines lines line-no acc)
  (if (null? lines)
      (reverse acc)
      (let ((match (regexp-exec debt-rx (car lines))))
        (if match
            (let* ((raw (string-trim-both (match:substring match 2)))
                   (item (parse-debt-comment raw)))
              (scan-debt-lines (cdr lines) (+ line-no 1)
                               (cons (list line-no item) acc)))
            (scan-debt-lines (cdr lines) (+ line-no 1) acc)))))

(define (harvest-debt)
  "Scan the repository for DEBT comments and print the Markdown ledger."
  (let* ((files (walk-files "." (lambda (rel) #t)))
         (groups
          (let loop ((rest files) (acc '()))
            (if (null? rest)
                (reverse acc)
                (let* ((rel (car rest))
                       (content (read-file-safe (string-append "./" rel)))
                       (entries (if content
                                    (scan-debt-lines
                                     (string-split content #\newline) 1 '())
                                    '())))
                  (if (null? entries)
                      (loop (cdr rest) acc)
                      (loop (cdr rest) (cons (cons rel entries) acc)))))))
         (total (apply + 0 (map (lambda (group) (length (cdr group))) groups)))
         (no-trigger
          (apply + 0
                 (map (lambda (group)
                        (count (lambda (entry)
                                 (not (assoc-ref (cadr entry) 'has-trigger)))
                               (cdr group)))
                      groups))))
    (if (= total 0)
        (display "No debt. Clean ledger.\n")
        (begin
          (display "## DEBT FIXMES\n\n")
          (for-each
           (lambda (group)
             (format #t "### ~a~%" (car group))
             (for-each
              (lambda (entry)
                (display (debt-entry (car group) (car entry) (cadr entry)))
                (newline))
              (cdr group))
             (newline))
           groups)
          (display "---\n")
          (format #t "**Total markers:** ~a | **Lacking trigger (`no-trigger`):** ~a~%"
                  total no-trigger)))))

;;; -------------------------------------------------------------------- MCP

(define source-extensions '(".ts" ".tsx" ".js" ".jsx"))
(define root-sources
  '("server.js" "vite.config.js" "entry-client.js"
    "server.ts" "vite.config.ts" "entry-client.ts"))

(define (has-source-extension? path)
  (any (lambda (ext) (string-suffix? ext path)) source-extensions))

(define (source-files)
  (append
   (append-map (lambda (dir)
                 (if (directory? dir)
                     (map (lambda (rel) (string-append dir "/" rel))
                          (walk-files dir has-source-extension?))
                     '()))
               '("tools" "assets/static"))
   (filter (lambda (file) (file-exists? file)) root-sources)))

(define export-rx
  (make-regexp
   "^[ \t]*export[ \t]+((default[ \t]+)?(async[ \t]+)?(function|class)|const|interface|type|enum)[ \t]+([A-Za-z0-9_]+)"))

(define reexport-rx
  (make-regexp "^[ \t]*export[ \t]*\\{[^}]*\\b([A-Za-z0-9_]+)\\b[^}]*\\}"))

(define (split-lines text)
  (string-split text #\newline))

(define (classify-kind line)
  (cond
    ((string-contains line "interface") "interface")
    ((or (string-contains line "function") (string-contains line "async"))
     "function")
    ((string-contains line "class") "class")
    ((string-contains line "type") "type")
    ((string-contains line "enum") "enum")
    (else "const")))

(define (scan-source file content wanted)
  (let loop ((lines (split-lines content))
             (line-no 1)
             (hits '()))
    (if (null? lines)
        (reverse hits)
        (let* ((line (car lines))
               (skip? (let ((trimmed (string-trim-both line)))
                        (or (string-prefix? "//" trimmed)
                            (and (not (string-null? trimmed))
                                 (char=? (string-ref trimmed 0) #\*))
                            (string-prefix? "/*" trimmed)))))
          (if skip?
              (loop (cdr lines) (+ line-no 1) hits)
              (let* ((match (regexp-exec export-rx line))
                     (name (and match (match:substring match 5)))
                     (hit? (and match
                                (or (not wanted) (string=? name wanted))))
                     (hits (if hit?
                               (cons (list (cons 'file file)
                                           (cons 'line line-no)
                                           (cons 'kind (classify-kind line))
                                           (cons 'text (string-trim-both line)))
                                     hits)
                               hits)))
                (if (and hit? wanted)
                    (loop (cdr lines) (+ line-no 1) hits)
                    (let ((reexport (regexp-exec reexport-rx line)))
                      (let ((hits
                             (if (and reexport
                                      (or (not wanted)
                                          (string=? (match:substring reexport 1)
                                                    wanted)))
                                 (cons (list (cons 'file file)
                                             (cons 'line line-no)
                                             (cons 'kind "reexport")
                                             (cons 'text (string-trim-both line)))
                                       hits)
                                 hits)))
                        (loop (cdr lines) (+ line-no 1) hits))))))))))

(define (where-is name)
  (let loop ((files (source-files)) (hits '()))
    (if (null? files)
        (reverse hits)
        (let ((content (read-file-safe (car files))))
          (loop (cdr files)
                (if content
                    (append (reverse (scan-source (car files) content name))
                            hits)
                    hits))))))

(define (resolve-module query)
  (let ((norm (string-join (string-split (string-trim-both query) #\\) "/")))
    (let loop ((exts (cons "" source-extensions)))
      (if (null? exts)
          (let loop ((files (source-files)))
            (if (null? files)
                #f
                (let* ((file (car files))
                       (slash (string-rindex file #\/))
                       (base (if slash (substring file (+ slash 1)) file))
                       (dot (string-rindex base #\.))
                       (no-ext (if dot (substring base 0 dot) base)))
                  (if (string=? no-ext norm)
                      file
                      (loop (cdr files))))))
          (let ((candidate (string-append norm (car exts))))
            (if (file-exists? candidate)
                candidate
                (loop (cdr exts))))))))

(define (outline module)
  (let ((resolved (resolve-module module)))
    (if (not resolved)
        '()
        (let ((content (read-file-safe resolved)))
          (if content
              (scan-source resolved content #f)
              '())))))

(define (references-to name)
  (let ((pattern (make-regexp
                  (string-append "\\b" (regexp-quote name) "\\b"))))
    (let loop ((files (source-files)) (hits '()))
      (if (null? files)
          (reverse hits)
          (let ((content (read-file-safe (car files))))
            (if (not content)
                (loop (cdr files) hits)
                (let line-loop ((lines (split-lines content))
                                (line-no 1)
                                (hits hits))
                  (if (null? lines)
                      (loop (cdr files) hits)
                      (let* ((line (car lines))
                             (trimmed (string-trim-both line))
                             (skip? (or (string-prefix? "//" trimmed)
                                        (and (not (string-null? trimmed))
                                             (char=? (string-ref trimmed 0) #\*))
                                        (string-prefix? "/*" trimmed))))
                        (if (or skip? (not (regexp-exec pattern line)))
                            (line-loop (cdr lines) (+ line-no 1) hits)
                            (line-loop
                             (cdr lines) (+ line-no 1)
                             (cons (list (cons 'file (car files))
                                         (cons 'line line-no)
                                         (cons 'kind "ref")
                                         (cons 'text (string-trim-both line)))
                                   hits))))))))))))

(define (hit-value hit key) (assoc-ref hit key))

(define (format-hits hits label)
  (if (null? hits)
      (string-append label ": none")
      (string-append
       label ":\n"
       (string-join
        (map (lambda (hit)
               (string-append "  " (hit-value hit 'file) ":"
                              (number->string (hit-value hit 'line))
                              "  [" (hit-value hit 'kind) "] "
                              (hit-value hit 'text)))
             hits)
        "\n"))))

(define (require-arg tool-name param value)
  (if (and (string? value)
           (not (string-null? (string-trim-both value))))
      value
      (begin
        (format (current-error-port)
                "[MCP] Invalid args for ~a: ~a missing or empty\n"
                tool-name param)
        #f)))

(define (tool-object name description prop desc required)
  (list (cons "name" name)
        (cons "description" description)
        (cons "inputSchema"
              (list (cons "type" "object")
                    (cons "properties"
                          (list (cons prop
                                      (list (cons "type" "string")
                                            (cons "description" desc)))))
                    (cons "required" (vector required))))))

(define tools
  (vector
   (tool-object
    "where_is"
    "Find every exported definition matching a symbol name across the \n            project TypeScript TSX source. Returns file, line, kind, and\n            declaration text."
    "name" "Symbol name to search for" "name")
   (tool-object
    "outline"
    "List all exported symbols from one source file with declaration \n            kind and line number. Accepts a relative path, full path, or\n            basename."
    "module" "Module path or name e.g. lib/debt_harvester" "module")
   (tool-object
    "references_to"
    "Find every line where a symbol name appears as a word-boundary \n            match across project source files. Skips comment-only lines.\n            Text-based not AST."
    "name" "Symbol name to search for" "name")))

(define (json-id-pairs req)
  (let ((pair (assoc "id" req)))
    (if pair (list (cons "id" (cdr pair))) '())))

(define (jsonrpc-response req result)
  (append (list (cons "jsonrpc" "2.0"))
          (json-id-pairs req)
          (list (cons "result" result))))

(define (jsonrpc-error req code message)
  (append (list (cons "jsonrpc" "2.0"))
          (json-id-pairs req)
          (list (cons "error" (list (cons "code" code)
                                    (cons "message" message))))))

(define (process-request req)
  (let ((method (assoc-ref req "method"))
        (id (assoc-ref req "id")))
    (cond
      ((equal? method "initialize")
       (jsonrpc-response
        req
        (list (cons "protocolVersion" "2024-11-05")
              (cons "capabilities" (list (cons "tools" '())))
              (cons "serverInfo"
                    (list (cons "name" "urutau-codebase-search")
                          (cons "version" "1.0.0"))))))
      ((equal? method "tools/list")
       (jsonrpc-response req (list (cons "tools" tools))))
      ((equal? method "tools/call")
       (let* ((params (assoc-ref req "params"))
              (tool-name (and params (assoc-ref params "name")))
              (args (or (and params (assoc-ref params "arguments")) '())))
         (let ((text
                (cond
                  ((or (equal? tool-name "where_is")
                       (equal? tool-name "references_to"))
                   (let ((value (require-arg tool-name "name"
                                             (assoc-ref args "name"))))
                     (if (not value)
                         "Error: name parameter required and non-empty"
                         (let* ((hits (if (equal? tool-name "where_is")
                                          (where-is value)
                                          (references-to value)))
                                (noun (if (equal? tool-name "where_is")
                                          "definition(s) of"
                                          "reference(s) to")))
                           (format-hits
                            hits
                            (string-append
                             (number->string (length hits)) " " noun " "
                             (scm->json-string value #:pretty #f)))))))
                  ((equal? tool-name "outline")
                   (let ((value (require-arg tool-name "module"
                                             (assoc-ref args "module"))))
                     (if (not value)
                         "Error: module parameter required and non-empty"
                         (let ((hits (outline value)))
                           (if (null? hits)
                               (string-append
                                "No module matching "
                                (scm->json-string value #:pretty #f)
                                " or no exports found")
                               (format-hits
                                hits
                                (string-append
                                 (number->string (length hits))
                                 " export(s) from "
                                 (hit-value (car hits) 'file))))))))
                  (else #f))))
           (if (not text)
               (jsonrpc-error req -32601 (string-append "Unknown tool: "
                                                        (if tool-name tool-name "")))
               (jsonrpc-response
                req
                (list (cons "content"
                            (vector (list (cons "type" "text")
                                          (cons "text" text))))))))))
      ((and (string? method)
            (not (string-prefix? "notifications/" method)))
       (jsonrpc-error req -32601 (string-append "Method not found: " method)))
      (else #f))))

(define (parse-error-response)
  (list (cons "jsonrpc" "2.0")
        (cons "id" 'null)
        (cons "error" (list (cons "code" -32700)
                            (cons "message" "Parse error")))))

(define (run-mcp-server)
  "Serve the stdio JSON-RPC MCP protocol. Returns on EOF."
  (let loop ()
    (let ((line (read-line (current-input-port))))
      (unless (eof-object? line)
        (let ((trimmed (string-trim-both line)))
          (unless (string-null? trimmed)
            (let ((response
                   (catch #t
                     (lambda ()
                       (let* ((req (json-string->scm trimmed))
                              (res (process-request req)))
                         (if res
                             (scm->json-string res #:pretty #f)
                             #f)))
                     (lambda _
                       (scm->json-string (parse-error-response)
                                         #:pretty #f)))))
              (when response
                (display response)
                (newline)
                (force-output)))))
        (loop)))))
;;; code-tools.scm ends here.
