#!/usr/bin/env -S guile -L . -L tools/lib -s
!#
;;; code-tools.scm --- CLI for the debt ledger and codebase-search MCP -*- mode: scheme; -*-
;;; SPDX-License-Identifier: AGPL-3.0-or-later
;;; Copyright © 2024-2026 Urutau-Ltd <softwarelibre@urutau-ltd.org>

(use-modules (ice-9 format)
             (code-tools))

(define args (cdr (command-line)))

(cond
  [(and (pair? args) (string=? (car args) "harvest"))
   (harvest-debt)]
  [(or (null? args) (string=? (car args) "mcp"))
   (run-mcp-server)]
  [else
    (format (current-error-port)
            "code-tools: usage: code-tools.scm [harvest|mcp]\n")
    (exit 2)])
;;; code-tools.scm ends here.
