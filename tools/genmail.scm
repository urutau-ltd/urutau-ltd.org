#!/usr/bin/env -S guile -s
!#
;;; genmail.scm --- contact challenge encoder/decoder -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>
;;;
;;; Replacement for genmail.pl.  The v2 challenge is the UTF-8 address masked
;;; with a seed, reversed, rotated, base64url encoded and split into four
;;; fragments; the prefix records the byte length.  Legacy challenges
;;; (base64 of the reversed hex) still decode.

(use-modules (ice-9 format)
             (ice-9 match)
             (rnrs bytevectors)
             (srfi srfi-1)
             (srfi srfi-13)
             (srfi srfi-19))

(define default-env-var "GENMAIL_TARGET")
(define contact-prompt "Desafío de Contacto")
(define decode-prompt "Prueba de decoding")
(define verify-prompt "Verificacion exitosa")
(define challenge-prefix "u2")
(define mask-seed "Urutau::Contact::v2")
(define reorder '(1 3 0 2))
(define restore '(2 0 3 1))
(define version "v1.0.0")

;;; ------------------------------------------------------------------- bytes

(define (string->bytes value) (bytevector->u8-list (string->utf8 value)))
(define (bytes->string bytes)
  (utf8->string (u8-list->bytevector bytes)))

(define (mask-byte index size)
  (let* ((seed-length (string-length mask-seed))
         (seed-index (modulo (+ index size) seed-length))
         (seed-value (char->integer
                      (string-ref mask-seed seed-index))))
    (logand 255
            (+ seed-value (* size 17) (* index 31) seed-length))))

(define (rotation size)
  (if (< size 2) 0 (+ (modulo size 5) 1)))

(define (rotate-right values shift)
  (let ((size (length values)))
    (cond [(or (< size 2) (zero? shift)) values]
          [else
            (let ((k (modulo shift size)))
              (append (take-right values k) (drop-right values k)))])))

(define (rotate-left values shift)
  (let ((size (length values)))
    (cond [(or (< size 2) (zero? shift)) values]
          [else
            (let ((k (modulo shift size)))
              (append (drop values k) (take values k)))])))

(define (transform bytes size)
  (rotate-right
   (reverse (map (lambda (byte index)
                   (logxor byte (mask-byte index size)))
                 bytes (iota (length bytes))))
   (rotation size)))

(define (inverse-transform bytes size)
  (map (lambda (byte index)
         (logxor byte (mask-byte index size)))
       (reverse (rotate-left bytes (rotation size)))
       (iota (length bytes))))

;;; ------------------------------------------------------------------ base64

(define alphabet
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")

(define (base64-encode bytes)
  (define (char-at value) (string-ref alphabet value))
  (let loop ((rest bytes) (out '()))
    (match rest
      [() (list->string (reverse out))]
      [(a b c . more)
       (let ((value (+ (ash a 16) (ash b 8) c)))
         (loop more
               (cons (char-at (logand 63 value))
                     (cons (char-at (logand 63 (ash value -6)))
                           (cons (char-at (logand 63 (ash value -12)))
                                 (cons (char-at (logand 63 (ash value -18)))
                                       out))))))]
      [(a b)
       (let ((value (+ (ash a 8) b)))
         (loop '()
               (cons #\=
                     (cons (char-at (logand 63 (ash value 2)))
                           (cons (char-at (logand 63 (ash value -4)))
                                 (cons (char-at (logand 63 (ash value -10)))
                                       out))))))]
      [(a)
       (loop '()
             (cons #\=
                   (cons #\=
                         (cons (char-at (logand 63 (ash a 4)))
                               (cons (char-at (logand 63 (ash a -2)))
                                     out)))))])))

(define (base64-decode value)
  (define (value-of char)
    (cond [(char=? char #\=) -2]
          [(string-index alphabet char) => identity]
          [else -1]))
  (let loop ((chars (string->list
                     (string-map (lambda (c)
                                   (cond [(char=? c #\-) #\+]
                                         [(char=? c #\_) #\/]
                                         [else c]))
                                 (string-filter
                                  (lambda (c) (not (char-whitespace? c)))
                                  value))))
             (acc '()))
    (match chars
      [() (reverse acc)]
      [(a b c d . more)
       (let ((a-val (value-of a)) (b-val (value-of b)) (c-val (value-of c))
             (d-val (value-of d)))
         (if (or (< a-val 0) (< b-val 0) (= c-val -1) (= d-val -1))
           (error "invalid base64")
           (let* ((triple (+ (ash a-val 18) (ash b-val 12)
                             (ash (max c-val 0) 6) (max d-val 0)))
                  (bytes (list (logand 255 (ash triple -16))
                               (logand 255 (ash triple -8))
                               (logand 255 triple)))
                  (count (cond [(= c-val -2) 1] [(= d-val -2) 2] [else 3])))
             (loop more (append (reverse (take bytes count)) acc)))))]
      [_ (error "invalid base64 length")])))

(define (base64url-encode bytes)
  (string-filter (lambda (c) (not (char=? c #\=)))
                 (string-map (lambda (c)
                               (cond [(char=? c #\+) #\-]
                                     [(char=? c #\/) #\_]
                                     [else c]))
                             (base64-encode bytes))))

(define (base64url-decode value)
  (let* ((padded (string-map (lambda (c)
                               (cond [(char=? c #\-) #\+]
                                     [(char=? c #\_) #\/]
                                     [else c]))
                             value))
         (padding (modulo (- 4 (modulo (string-length padded) 4)) 4)))
    (base64-decode (string-append padded (make-string padding #\=)))))

;;; --------------------------------------------------------------------- hex

(define (bytes->hex bytes)
  (string-concatenate (map (lambda (b) (format #f "~2,'0x" b)) bytes)))

(define (hex->bytes hex)
  (if (odd? (string-length hex))
    (error "odd-length hexadecimal payload")
    (let loop ((chars (string->list hex)) (acc '()))
      (if (null? chars) (reverse acc)
        (loop (cddr chars)
              (cons (string->number (list->string (take chars 2)) 16)
                    acc))))))

;;; ---------------------------------------------------------------- challenge

(define (normalize value)
  (string-filter (lambda (c) (not (char-whitespace? c))) value))

(define (split-body body parts)
  (let* ((length (string-length body))
         (base (quotient length parts))
         (extra (modulo length parts)))
    (let loop ((index 0) (offset 0) (acc '()))
      (if (= index parts)
        (reverse acc)
        (let ((size (+ base (if (< index extra) 1 0))))
          (loop (+ index 1) (+ offset size)
                (cons (substring body offset (+ offset size)) acc)))))))

(define (build-v2 email)
  (let* ((bytes (string->bytes email))
         (length (length bytes))
         (body (base64url-encode (transform bytes length)))
         (parts (split-body body 4))
         (reordered (map (lambda (i) (list-ref parts i)) reorder)))
    (string-join (append (list challenge-prefix (format #f "~x" length))
                         reordered)
                 ".")))

(define (decode-v2 challenge)
  (let* ((parts (string-split challenge #\.)))
    (when (or (not (= (length parts) 6))
            (not (string=? (car parts) challenge-prefix)))
      (error "invalid v2 challenge format"))
    (let* ((length (string->number (cadr parts) 16))
           (ordered (drop parts 2))
           (restored (map (lambda (i) (list-ref ordered i)) restore))
           (bytes (base64url-decode (string-join restored "")))
           (decoded (bytes->string (inverse-transform bytes length))))
      (unless (= (bytevector-length (string->utf8 decoded)) length)
        (error "decoded challenge length mismatch"))
      decoded)))

(define (decode-legacy challenge)
  (unless (string-every
           (lambda (c)
             (or (char-alphabetic? c) (char-numeric? c)
               (char=? c #\+) (char=? c #\/) (char=? c #\=)))
           challenge)
    (error "challenge contains invalid base64 characters"))
  (bytes->string (reverse (hex->bytes (bytes->string
                                       (reverse (base64-decode challenge)))))))

(define (decode-challenge challenge)
  (let ((value (normalize challenge)))
    (if (string-prefix? (string-append challenge-prefix ".") value)
      (decode-v2 value)
      (decode-legacy value))))

;;; --------------------------------------------------------------------- CLI

(define (say . parts) (for-each display parts) (newline))
(define (fail . parts)
  (for-each display parts)
  (newline (current-error-port))
  (exit 2))

(define (usage)
  (say "usage: genmail.scm --email ADDRESS | --decode --challenge STRING")
  (say "       genmail.scm --verify-challenge --challenge STRING --email ADDRESS")
  (exit 1))

(define (timestamp)
  (date->string (current-date) "~Y-~m-~d ~H:~M:~S"))

(define (log verbose message)
  (when verbose
    (format (current-error-port) "[~a] ~a~%" (timestamp) message)))

(define (output challenge email verified?)
  (say contact-prompt ": " challenge)
  (say decode-prompt ":")
  (say email)
  (when verified? (say verify-prompt)))

(define (parse-options args)
  (let loop ((rest args)
             (options (list (cons 'env default-env-var)
                            (cons 'verbose #f)
                            (cons 'decode #f)
                            (cons 'verify #f))))
    (match rest
      [() options]
      [("--email" value . more)
       (loop more (acons 'email value options))]
      [("--env" value . more) (loop more (acons 'env value options))]
      [("--challenge" value . more)
       (loop more (acons 'challenge value options))]
      [("--decode" . more) (loop more (acons 'decode #t options))]
      [("--no-decode" . more) (loop more (acons 'decode #f options))]
      [("--verify-challenge" . more)
       (loop more (acons 'verify #t options))]
      [("--no-verify-challenge" . more)
       (loop more (acons 'verify #f options))]
      [("--verbose" . more) (loop more (acons 'verbose #t options))]
      [("--no-verbose" . more) (loop more (acons 'verbose #f options))]
      [("-v" . more) (loop more (acons 'verbose #t options))]
      [("--version" . more) (say version) (exit 0)]
      [(or "--help" "-h" "?" . _) (usage)]
      [("--man" "--longhelp" "??" . _) (usage)]
      [(unknown . more)
       (if (string-prefix? "-" unknown)
         (fail "genmail: unknown option " unknown)
         (loop more options))])))

(define (option options key)
  (assoc-ref options key))

(define (fetch-email options)
  (or (let ((email (option options 'email)))
        (and email (not (string-null? email)) email))
    (let* ((env-var (option options 'env))
           (value (getenv env-var)))
      (if (and value (not (string-null? value)))
        (begin
          (log (option options 'verbose)
               (format #f "Falling back to $~a environment variable."
                       env-var))
          value)
        (fail "genmail: missing e-mail address; pass --email or set $"
              env-var)))))

(define (fetch-challenge options)
  (let ((challenge (option options 'challenge)))
    (if (and challenge (not (string-null? challenge)))
      challenge
      (fail "genmail: missing challenge; pass --challenge"))))

(let* ((options (parse-options (cdr (command-line))))
       (decode? (option options 'decode))
       (verify? (option options 'verify)))
  (when (and decode? verify?)
    (fail "genmail: --decode and --verify-challenge are mutually exclusive"))
  (cond
    [decode?
      (let* ((challenge (fetch-challenge options))
             (normalized (normalize challenge)))
        (log (option options 'verbose) "Decoding provided challenge.")
        (output normalized (decode-challenge challenge) #f))]
    [verify?
      (let* ((challenge (fetch-challenge options))
             (email (fetch-email options))
             (normalized (normalize challenge))
             (decoded (decode-challenge challenge)))
        (log (option options 'verbose) (format #f "Verifying against <~a>." email))
        (unless (string=? decoded email)
          (fail "genmail: challenge decodes to <" decoded
                ">, which differs from <" email ">"))
        (unless (string=? normalized (build-v2 email))
          (fail "genmail: supplied challenge is not the canonical encoding"))
        (output normalized decoded #t))]
    [else
      (let* ((email (fetch-email options))
             (challenge (build-v2 email)))
        (log (option options 'verbose) (format #f "Using e-mail <~a>." email))
        (unless (string=? (decode-challenge challenge) email)
          (fail "genmail: roundtrip mismatch"))
        (output challenge email #f))]))
