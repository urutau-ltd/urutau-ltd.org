#!/usr/bin/env bash
# tools/dev.sh --- inotify development loop for the Org publisher.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Watches content/, tools/, assets/ and site.el with inotifywait.  A single Org
# edit republishes only that file; structural changes force a full export.  The
# Deno server keeps serving public/ and reloading the browser.
set -u

cd "$(dirname "$0")/.." || exit 1

PORT="${URUTAU_PORT:-8000}"
SERVE=1
for arg in "$@"; do
    case "$arg" in
        --no-serve) SERVE=0 ;;
        *)
            printf 'dev: unknown option %s\n' "$arg" >&2
            exit 2
            ;;
    esac
done

EVENTS="close_write,moved_to,create,delete"
WATCH=(content tools assets site.el)

log() { printf '\033[1;32m[dev]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[dev]\033[0m %s\n' "$*" >&2; }

SERVER_PID=""
cleanup() {
    trap - INT TERM EXIT
    if [ -n "$SERVER_PID" ]; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
    exit 0
}
trap cleanup INT TERM EXIT

publish() {
    local mode="$1"
    shift
    if [ "$mode" = full ]; then
        log "full export"
        URUTAU_DRAFTS=include URUTAU_FORCE=1 \
            emacs -Q --batch -l ./site.el || return 1
    else
        local IFS=':'
        local files="$*"
        log "publish $files"
        URUTAU_DRAFTS=include URUTAU_FILES="$files" URUTAU_SKIP_ASSETS=1 \
            emacs -Q --batch -l ./site.el || return 1
    fi
    log "post-process"
    URUTAU_DRAFTS=include deno run -P=publish tools/publish.ts || return 1
}

assets() {
    log "rebuilding client assets"
    deno task build || return 1
    deno task labels || return 1
    # assets/static is copied by site.el, not by Vite.
    URUTAU_DRAFTS=include emacs -Q --batch -l ./site.el || return 1
}

ignore_path() {
    case "$1" in
        *~|*/.#*|*/#*#|*.swp|*.tmp|*.bak) return 0 ;;
        *) return 1 ;;
    esac
}

is_org() {
    case "$1" in
        content/*.org) return 0 ;;
        *) return 1 ;;
    esac
}

log "watching content/, tools/, assets/, site.el"
if [ "$SERVE" -eq 1 ]; then
    log "serving public/ on http://127.0.0.1:$PORT/"
    URUTAU_DEV=1 URUTAU_PORT="$PORT" deno task serve &
    SERVER_PID=$!
fi

while true; do
    # Process substitution keeps the loop in this shell so the arrays survive.
    while IFS='|' read -r event path; do
        [ -n "$path" ] || continue
        ignore_path "$path" && continue

        events=("$event")
        paths=("$path")

        # Coalesce the burst that editors and git produce.
        while IFS='|' read -r -t 0.08 e p; do
            [ -n "$p" ] || continue
            events+=("$e")
            paths+=("$p")
        done

        full=0
        run_assets=0
        run_tools=0
        org_files=()

        for i in "${!paths[@]}"; do
            p="${paths[$i]}"
            e="${events[$i]}"
            case "$p" in
                site.el)
                    full=1
                    ;;
                content/*)
                    if is_org "$p"; then
                        case "$e" in
                            *CREATE*|*DELETE*|*MOVED_FROM*|*MOVED_TO*)
                                full=1
                                ;;
                            *) org_files+=("$p") ;;
                        esac
                    fi
                    ;;
                tools/*)
                    run_tools=1
                    ;;
                assets/*)
                    run_assets=1
                    ;;
            esac
        done

        if [ "$full" -eq 1 ]; then
            publish full
        elif [ "${#org_files[@]}" -gt 0 ]; then
            mapfile -t org_files < <(printf '%s\n' "${org_files[@]}" | sort -u)
            if [ "${#org_files[@]}" -gt 5 ]; then
                # A full export is cheaper than six cold Emacs startups.
                publish full
            else
                publish files "${org_files[@]}"
            fi
        elif [ "$run_tools" -eq 1 ]; then
            log "post-process (tools changed)"
            URUTAU_DRAFTS=include deno run -P=publish tools/publish.ts || true
        fi

        if [ "$run_assets" -eq 1 ]; then
            assets
        fi
    done < <(inotifywait -m -r -e "$EVENTS" --format '%e|%w%f' "${WATCH[@]}")
    status=$?
    if [ "$status" -eq 0 ]; then
        break
    fi
    warn "inotifywait exited ($status); restarting"
    sleep 0.2
done
