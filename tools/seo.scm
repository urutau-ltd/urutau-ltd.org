#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; seo.scm --- SEO checks for the published HTML -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Port of Lume's seo plugin checks used by v1, with the same body limits
;;; (60..30000 words, 42% common words).  It reads public/**/*.html, reports
;;; per-page findings, and never touches the tree.  Only ice-9 and SRFI.

(use-modules (ice-9 format)
             (ice-9 regex)
             (ice-9 textual-ports)
             (srfi srfi-1)
             (srfi srfi-13))

(define repo (dirname (dirname (canonicalize-path (current-filename)))))
(chdir repo)

(define public "public")
(define strict? #f)

(let loop ((args (cdr (command-line))))
  (when (pair? args)
    (cond
      [(string=? (car args) "--out-dir")
       (unless (pair? (cdr args))
         (format (current-error-port) "seo: --out-dir needs a path\n")
         (exit 2))
       (set! public (cadr args))
       (loop (cddr args))]
      [(string=? (car args) "--strict")
       (set! strict? #t)
       (loop (cdr args))]
      [else
        (format (current-error-port) "seo: unknown option ~a\n" (car args))
        (exit 2)])))

(define common-words
  '("the" "a" "an" "and" "but" "or" "nor" "for"
    "so" "yet" "to" "in" "at" "on" "by" "with"
    "of" "from" "as" "is" "are" "was" "were" "be"
    "been" "have" "has" "had" "do" "does" "did" "will"
    "would" "can" "could" "should" "may" "might" "must" "i"
    "you" "he" "she" "it" "we" "they" "me" "him"
    "her" "us" "them" "my" "your" "his" "hers" "its"
    "our" "their" "this" "that" "these" "those" "one" "two"
    "three" "four" "five" "first" "last" "new" "good" "bad"
    "man" "woman" "child" "time" "year" "day" "night" "now"
    "then" "very" "much" "many" "some" "all" "any" "most"
    "other" "more" "out" "up" "down" "over" "under" "again"
    "also" "however" "therefore" "because" "since" "while" "before" "after"
    "if" "unless" "though" "although" "even" "still" "yet" "now"
    "just" "only" "well" "too" "very" "quite" "rather" "really"
    "almost" "enough" "about" "above" "across" "after" "against" "along"
    "among" "around" "at" "before" "behind" "below" "beneath" "beside"
    "besides" "between" "beyond" "but" "by" "down" "during" "except"
    "for" "from" "in" "inside" "into" "like" "near" "next"
    "of" "off" "on" "onto" "out" "outside" "over" "past"
    "round" "since" "through" "throughout" "to" "toward" "towards" "under"
    "underneath" "until" "up" "upon" "up to" "with" "within" "without"
    "about" "above" "across" "after" "against" "along" "amid" "among"
    "around" "as" "at" "before" "behind" "below" "beneath" "beside"
    "besides" "between" "beyond" "but" "by" "down"))

(define common-set
  (let ((table (make-hash-table)))
    (for-each (lambda (word) (hash-set! table word #t)) common-words)
    table))

;;; ------------------------------------------------------------------ helpers

(define (html-files)
  (define (walk dir rel acc)
    (let ((port (opendir dir)))
      (let loop ((acc acc))
        (let ((entry (readdir port)))
          (if (eof-object? entry)
            (begin (closedir port) acc)
            (if (member entry '("." ".."))
              (loop acc)
              (let ((path (string-append dir "/" entry))
                    (relpath (string-append rel entry)))
                (cond
                  [(eq? (stat:type (stat path)) 'directory)
                   (loop (walk path (string-append relpath "/") acc))]
                  [(string-prefix? "assets/" relpath)
                   (loop acc)]
                  [(string-suffix? ".html" entry)
                   (loop (cons relpath acc))]
                  [else (loop acc)]))))))))
  (reverse (walk public "" '())))

(define (file->url file)
  (cond
    [(string=? file "index.html") "/"]
    [(string-suffix? "/index.html" file)
     (string-append "/" (string-drop-right file 10))]
    [else (string-append "/" file)]))

(define (read-public file)
  (call-with-input-file (string-append public "/" file) get-string-all))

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
  (if (not (string-contains text "&"))
      text
      (let loop ((start 0) (parts '()))
        (let ((match (regexp-exec entity-rx text start)))
          (if match
              (loop (match:end match 0)
                    (cons (entity-value (match:substring match 1)
                                        (match:substring match 0))
                          (cons (substring text start (match:start match 0))
                                parts)))
              (string-concatenate
               (reverse (cons (substring text start) parts))))))))

(define (tag-end text start)
  "Index of the `>' closing the tag starting at START, respecting quotes."
  (let ((len (string-length text)))
    (if (and (<= (+ start 4) len)
          (string=? (substring text start (+ start 4)) "<!--"))
      (let ((close (string-contains text "-->" (+ start 4))))
        (and close (+ close 2)))
      (let loop ((i (+ start 1)) (quote #f))
        (if (>= i len)
          #f
          (let ((c (string-ref text i)))
            (cond
              [quote
                (if (char=? c quote)
                  (loop (+ i 1) #f)
                  (loop (+ i 1) quote))]
              [(or (char=? c #\") (char=? c #\'))
               (loop (+ i 1) c)]
              [(char=? c #\>) i]
              [else (loop (+ i 1) #f)])))))))

(define (strip-tags text)
  (let ((len (string-length text)))
    (let loop ((i 0) (start 0) (parts '()))
      (if (>= i len)
        (string-concatenate
         (reverse (cons (substring text start) parts)))
        (if (char=? (string-ref text i) #\<)
          (let ((end (tag-end text i)))
            (if end
              (loop (+ end 1) (+ end 1)
                    (cons " " (cons (substring text start i) parts)))
              (string-concatenate
               (reverse (cons (substring text start) parts)))))
          (loop (+ i 1) start parts))))))

(define (normalize text)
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

(define (plain-text html)
  (normalize (decode-entities (strip-tags html))))

(define (word-char? c)
  (or (char-alphabetic? c) (char-numeric? c)))

(define (word-count text)
  (let ((len (string-length text)))
    (let loop ((i 0) (inside? #f) (count 0))
      (if (>= i len)
        count
        (if (word-char? (string-ref text i))
          (loop (+ i 1) #t (if inside? count (+ count 1)))
          (loop (+ i 1) #f count))))))

(define (lower-if-needed word)
  (if (string-any char-upper-case? word) (string-downcase word) word))

(define (sentence-count text)
  (let ((len (string-length text)))
    (let loop ((i 0) (count 0) (any #f))
      (if (>= i len)
        (if any (max 1 count) 0)
        (let ((c (string-ref text i)))
          (cond
            [(char-whitespace? c) (loop (+ i 1) count any)]
            [(memv c '(#\. #\! #\? #\…))
             (if (and (char=? c #\.)
                   (> i 0)
                   (< (+ i 1) len)
                   (char-numeric? (string-ref text (- i 1)))
                   (char-numeric? (string-ref text (+ i 1))))
               (loop (+ i 1) count any)
               (let skip ((j (+ i 1)))
                 (if (and (< j len)
                       (memv (string-ref text j) '(#\. #\! #\? #\…)))
                   (skip (+ j 1))
                   (loop j (+ count 1) #t))))]
            [else (loop (+ i 1) count #t)]))))))

(define (common-percentage-fallback text)
  (let ((len (string-length text))
        (words (make-hash-table)))
    (let loop ((i 0) (start #f))
      (if (>= i len)
        (begin
          (when start
            (hash-set! words (lower-if-needed (substring text start i)) #t))
          (let ((total 0) (common 0))
            (hash-for-each
             (lambda (word _)
               (set! total (+ total 1))
               (when (hash-ref common-set word) (set! common (+ common 1))))
             words)
            (if (zero? total) 0 (* 100.0 (/ common total)))))
        (if (word-char? (string-ref text i))
          (loop (+ i 1) (or start i))
          (begin
            (when start
              (hash-set! words (lower-if-needed (substring text start i)) #t))
            (loop (+ i 1) #f)))))))

(define (common-percentage text)
  (let ((lower (string-downcase text)))
    ;; For normal text, lowercasing the whole string once is much cheaper than
    ;; scanning every word for uppercase characters. Fall back when a character
    ;; expands under downcasing (e.g. U+0130), which would shift word boundaries.
    (if (not (= (string-length lower) (string-length text)))
        (common-percentage-fallback text)
        (let ((len (string-length lower))
              (words (make-hash-table)))
          (let loop ((i 0) (start #f))
            (if (>= i len)
                (begin
                  (when start
                    (hash-set! words (substring lower start i) #t))
                  (let ((total 0) (common 0))
                    (hash-for-each
                     (lambda (word _)
                       (set! total (+ total 1))
                       (when (hash-ref common-set word)
                         (set! common (+ common 1))))
                     words)
                    (if (zero? total) 0 (* 100.0 (/ common total)))))
                (if (word-char? (string-ref lower i))
                    (loop (+ i 1) (or start i))
                    (begin
                      (when start
                        (hash-set! words (substring lower start i) #t))
                      (loop (+ i 1) #f)))))))))

;;; -------------------------------------------------------------- HTML lookup

(define (tag-boundary? text i)
  (and (< i (string-length text))
    (let ((c (string-ref text i)))
      (or (char=? c #\>) (char-whitespace? c)))))

(define (element-text html tag)
  (let ((hit (string-contains-ci html (string-append "<" tag))))
    (if (and hit (tag-boundary? html (+ hit 1 (string-length tag))))
      (let ((gt (string-index html #\> (+ hit 1 (string-length tag)))))
        (if gt
          (let ((close (string-contains-ci html (string-append "</" tag)
                                           (+ gt 1))))
            (if close (substring html (+ gt 1) close) #f))
          #f))
      #f)))

(define (attr-value tag name)
  (let* ((double (make-regexp
                  (string-append "\\b" name "=\"([^\"]*)\"")
                  regexp/icase))
         (single (make-regexp
                  (string-append "\\b" name "='([^']*)'")
                  regexp/icase))
         (match (or (regexp-exec double tag)
                  (regexp-exec single tag))))
    (and match (decode-entities (match:substring match 1)))))

(define (attr-present? tag name)
  (let ((rx (make-regexp (string-append "\\b" name "\\s*=") regexp/icase)))
    (and (regexp-exec rx tag) #t)))

(define (meta-description html)
  (let loop ((search 0))
    (let ((hit (string-contains-ci html "<meta" search)))
      (if hit
        (let ((end (tag-end html hit)))
          (if end
            (let ((tag (substring html hit (+ end 1))))
              (if (and (tag-boundary? html (+ hit 5))
                    (string-contains-ci tag "name=\"description\""))
                  (let ((value (attr-value tag "content")))
                    (if value value (loop (+ end 1))))
                  (loop (+ end 1))))
            #f))
        #f))))

(define (headings html)
  (let loop ((pos 0) (found (quote ())))
    (let ((lt (string-index html #\< pos)))
      (if lt
        (let ((end (tag-end html lt)))
          (if end
            (let* ((start (+ lt 1))
                   (tag-len (- end start))
                   (first (and (> tag-len 0)
                            (char-downcase (string-ref html start))))
                   (second (and (> tag-len 1)
                             (string-ref html (+ start 1))))
                   (level (and first
                            (char=? first #\h)
                            second
                            (char>=? second #\1)
                            (char<=? second #\6)
                            (or (= tag-len 2)
                              (char-whitespace?
                               (string-ref html (+ start 2))))
                            (- (char->integer second)
                               (char->integer #\0)))))
              (if level
                (let ((close (string-contains-ci
                              html (string-append "</h" (number->string level))
                              (+ end 1))))
                  (if close
                    (let ((close-end (tag-end html close)))
                      (if close-end
                        (loop (+ close-end 1)
                              (cons (cons level
                                          (plain-text (substring html (+ end 1)
                                                                 close)))
                                    found))
                        (reverse found)))
                    (reverse found)))
                (loop (+ end 1) found)))
            (reverse found)))
        (reverse found)))))

(define (images html)
  (let loop ((pos 0) (found (quote ())))
    (let ((lt (string-index html #\< pos)))
      (if lt
        (let ((end (tag-end html lt)))
          (if end
            (let* ((start (+ lt 1))
                   (tag-len (- end start))
                   (is-img (and (>= tag-len 3)
                             (char=? (char-downcase (string-ref html start)) #\i)
                             (char=? (char-downcase
                                      (string-ref html (+ start 1))) #\m)
                             (char=? (char-downcase
                                      (string-ref html (+ start 2))) #\g)
                             (or (= tag-len 3)
                               (char-whitespace?
                                (string-ref html (+ start 3)))
                               (char=? (string-ref html (+ start 3)) #\/)))))
              (if is-img
                (let ((tag (substring html lt (+ end 1))))
                  (loop (+ end 1)
                        (cons (cons (and (attr-present? tag "alt")
                                      (or (attr-value tag "alt") ""))
                                    (attr-value tag "src"))
                              found)))
                (loop (+ end 1) found)))
            (reverse found)))
        (reverse found)))))

;;; --------------------------------------------------------------- validation

(define (conformity text unit min max max-common)
  (let ((count (case unit
                 [(grapheme character) (string-length text)]
                 [(word) (word-count text)]
                 [(sentence) (sentence-count text)]
                 [else 0])))
    (cond
      [(and min (< count min)) (list 'too-short count)]
      [(and max (> count max)) (list 'too-long count)]
      [(and max-common
            (let ((value (common-percentage text)))
              (and (>= value max-common) (list 'common value))))]
      [else #f])))

(define (unit-name unit)
  (case unit
    [(grapheme) "graphemes"]
    [(character) "characters"]
    [(word) "words"]
    [(sentence) "sentences"]
    [else (symbol->string unit)]))

(define (validation-errors html url titles descriptions)
  (let* ((title-raw (or (element-text html "title") ""))
         (title (plain-text title-raw))
         (description-raw (or (meta-description html) ""))
         (description (normalize description-raw))
         (all-headings (headings html))
         (h1s (filter (lambda (h) (= (car h) 1)) all-headings))
         (imgs (images html))
         (body (or (element-text html "body") ""))
         (body-text (plain-text body))
         (errors '()))
    (define (add! message) (set! errors (cons message errors)))
    ;; H1
    (cond
      [(null? h1s) (add! "[H1] No first-level heading elements found in document")]
      [(> (length h1s) 1)
       (add! "[H1] Multiple first-level heading elements found in document")]
      [else
        (let* ((text (cdr (car h1s)))
               (result (conformity text 'grapheme #f 80 45)))
          (when result
            (case (car result)
              [(too-long)
               (add! (format #f "[H1] Length (~a graphemes) exceeds maximum (80)"
                             (cadr result)))]
              [(common)
               (add! (format #f
                             "[H1] The number of common words (~a) exceeds the maximum (45)"
                             (cadr result)))])))])
    ;; Heading order
    (let loop ((rest all-headings) (previous 0))
      (when (pair? rest)
        (let ((level (caar rest)))
          (when (> level (+ previous 1))
            (add! (format #f "[Heading] Headings H~a is out of order." level)))
          (loop (cdr rest) level))))
    ;; Images
    (for-each
     (lambda (image)
       (let ((alt (car image))
             (src (cdr image)))
         (cond
           [(not alt)
            (add! (format #f "[IMG] No ALT text found for ~a" src))]
           [else
             (let ((result (conformity alt 'character 2 1500 #f)))
               (when result
                 (case (car result)
                   [(too-short)
                    (add! (format #f
                                  (string-append
                                   "[IMG] ALT length for ~a (~a characters) "
                                   "is less than minimum (2)")
                                  src (cadr result)))]
                   [(too-long)
                    (add! (format #f
                                  (string-append
                                   "[IMG] ALT length for ~a (~a characters) "
                                   "exceeds maximum (1500)")
                                  src (cadr result)))])))])))
     imgs)
    ;; Title
    (cond
      [(string-null? title)
       (add! "[TITLE] No TITLE element found in document")]
      [else
        (let ((result (conformity title 'grapheme #f 80 45)))
          (when result
            (case (car result)
              [(too-long)
               (add! (format #f
                             "[TITLE] Length (~a graphemes) exceeds maximum (80)"
                             (cadr result)))]
              [(common)
               (add! (format #f
                             "[TITLE] The number of common words (~a) exceeds the maximum (45)"
                             (cadr result)))])))
        (let* ((key (string-downcase (string-trim title)))
               (seen (hash-ref titles key '())))
          (when (pair? seen)
            (add! (format #f
                          "[TITLE] This title is duplicated in other pages (~a)"
                          (string-join (reverse seen) ", "))))
          (hash-set! titles key (cons url seen)))])
    ;; Duplicate description
    (unless (string-null? description)
      (let* ((key (string-downcase description))
             (seen (hash-ref descriptions key '())))
        (when (pair? seen)
          (add! (format #f
                        "[DESCRIPTION] The meta-description is duplicated in other pages (~a)"
                        (string-join (reverse seen) ", "))))
        (hash-set! descriptions key (cons url seen))))
    ;; Description
    (cond
      [(string-null? description)
       (add! "[DESCRIPTION] No meta-description found in document")]
      [else
        (let ((result (conformity description 'sentence 1 2 55)))
          (when result
            (case (car result)
              [(too-short)
               (add! (format #f
                             "[DESCRIPTION] The length (~a sentences) is less than minimum (1)"
                             (cadr result)))]
              [(too-long)
               (add! (format #f
                             "[DESCRIPTION] The length (~a sentences) exceeds maximum (2)"
                             (cadr result)))]
              [(common)
               (add! (format #f
                             (string-append
                              "[DESCRIPTION] The number of common words (~a) "
                              "exceeds the maximum (55)")
                             (cadr result)))])))])
    ;; Body
    (let ((result (conformity body-text 'word 60 30000 42)))
      (when result
        (case (car result)
          [(too-short)
           (add! (format #f
                         "[BODY] Length (~a words) is less than minimum (60)"
                         (cadr result)))]
          [(too-long)
           (add! (format #f
                         "[BODY] Length (~a words) exceeds maximum (30000)"
                         (cadr result)))]
          [(common)
           (add! (format #f
                         "[BODY] The number of common words (~a) exceeds the maximum (42)"
                         (cadr result)))])))
    (reverse errors)))

(define titles (make-hash-table))
(define descriptions (make-hash-table))

(define reports
  (filter-map
   (lambda (file)
     (let* ((html (read-public file))
            (url (file->url file))
            (errors (validation-errors html url titles descriptions)))
       (and (pair? errors) (cons url errors))))
   (html-files)))

(if (null? reports)
  (display "seo: no errors found\n")
  (begin
    (format #t "seo: ~a pages found with SEO errors!\n" (length reports))
    (for-each
     (lambda (report)
       (format #t "~a\n" (car report))
       (for-each (lambda (error) (format #t "  - ~a\n" error))
                 (cdr report)))
     reports)
    (when strict? (exit 1))))
;;; seo.scm ends here.
