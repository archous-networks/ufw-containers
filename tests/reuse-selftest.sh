#!/usr/bin/env bash
# tests/reuse-run.sh lets a merge or a RELEASE skip the tests, so what matters
# is when it must refuse. Each case is one good answer with one thing wrong.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1090
source "${SCRIPT:-$HERE/reuse-run.sh}"
T=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
fail=0
ART='{"artifacts":[{"name":"tested-tree-'$T'","expired":false,"workflow_run":{"id":7,"repository_id":1,"head_repository_id":1}}]}'
RUN='{"path":".github/workflows/test.yml","event":"pull_request"}'
JOBS='{"total_count":3,"jobs":[{"name":"bats","conclusion":"success"},{"name":"verdict","conclusion":"success"},{"name":"matrix-table","conclusion":"skipped"}]}'
reset() { A="$ART" R="$RUN" J="$JOBS" DOWN=""; }
api() {
    case "$1" in
        "$DOWN"*) [ -n "$DOWN" ] && return 22 ;;&
        actions/artifacts*) printf '%s' "$A" ;;
        */jobs*) printf '%s' "$J" ;;
        actions/runs/*) printf '%s' "$R" ;;
    esac
}
is() {   # label, wanted
    local got; got="$(find_run "${TREE:-$T}" 2>/dev/null)"
    if [ "$got" = "$2" ]; then echo "ok    $1"; else echo "FAIL  $1: wanted '$2', got '$got'"; fail=1; fi
    reset
}
reset
is "the same files, all green" 7
A="${ART/false/true}";                                  is "expired" ""
A="${ART/tested-tree-a/tested-tree-b}";                 is "other files" ""
A="${ART/\"head_repository_id\":1/\"head_repository_id\":2}"; is "a fork's run" ""
A='{"artifacts":[]}';                                   is "never tested" ""
R="${RUN/test.yml/other.yml}";                          is "another workflow" ""
R="${RUN/pull_request/schedule}";                       is "another trigger" ""
J="${JOBS/\"bats\",\"conclusion\":\"success\"/\"bats\",\"conclusion\":\"failure\"}";   is "a failed job" ""
J="${JOBS/\"bats\",\"conclusion\":\"success\"/\"bats\",\"conclusion\":\"skipped\"}";   is "a skipped test job" ""
J="${JOBS/\"bats\",\"conclusion\":\"success\"/\"coverage\",\"conclusion\":\"failure\"}"; is "coverage failed, which is allowed" 7
J="${JOBS/\"bats\",\"conclusion\":\"success\"/\"bats\",\"conclusion\":null}";          is "a job still running" ""
J="${JOBS/\"verdict\"/\"other\"}";                      is "no verdict" ""
J="${JOBS/count\":3/count\":120}";                      is "a job list cut short" ""
A='oops';                                               is "an answer that is not JSON" ""
DOWN=actions/artifacts;                                 is "GitHub not answering" ""
DOWN=actions/runs;                                      is "GitHub not answering later" ""
TREE="";                                                is "no tree" 7    # empty falls back to $T: a control
TREE="main";                                            is "not a tree id" ""
[ "$fail" -eq 0 ] && echo "reuse selftest: all good"
exit $fail
