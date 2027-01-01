#!/usr/bin/env bash
#
# Print an older copy of this tool, for the upgrade tests to upgrade FROM.
#
#   tests/prev-revision.sh prev     the revision before the current one
#   tests/prev-revision.sh legacy   the last release under the old name, ufw-docker
#
# One script because three callers need the same answer (the bats suite, the
# container legs and the VM legs), and because the file changed its name in
# 2.0.0: a `git log -- ufw-containers` alone finds no history before that.
# Needs full history and tags (fetch-depth: 0). Exits 1, printing nothing to
# stdout, when the answer is not available.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

show() {   # $1 = revision; the file under whichever name it had there
    git show "$1:ufw-containers" 2>/dev/null || git show "$1:ufw-docker" 2>/dev/null
}

case "${1:-}" in
    prev)
        rev="$(git log --format=%H -- ufw-containers ufw-docker 2>/dev/null | sed -n '2p')"
        [ -n "$rev" ] || { echo "no previous revision in this clone" >&2; exit 1; }
        show "$rev" ;;
    legacy)
        show v1.0.1 || { echo "tag v1.0.1 is not in this clone" >&2; exit 1; } ;;
    *) echo "usage: $0 prev|legacy" >&2; exit 2 ;;
esac
