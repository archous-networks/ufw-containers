#!/usr/bin/env bash
#
# Has exactly this code already passed every test? Prints the id of the CI run
# that proved it, or nothing.
#
#   tests/reuse-run.sh            # in CI, with GH_TOKEN and GITHUB_REPOSITORY
#
# A merge and a release used to repeat the pull request's whole run on the same
# files, half an hour each. The `verdict` job of a full, green run leaves an
# artifact named after the git TREE it tested, and that is looked up here. The
# tree and not the commit: a merge commit is new, its files are not.
#
# Every doubt prints nothing, which means "run the tests". It never fails.
set -uo pipefail

api() {   # $1 = path below the repository
    curl -fsS --max-time 20 --retry 2 -H "Authorization: Bearer ${GH_TOKEN:-}" \
        -H 'Accept: application/vnd.github+json' \
        "https://api.github.com/repos/$GITHUB_REPOSITORY/$1"
}

# Ids of runs in THIS repository that left the artifact. A fork can upload an
# artifact with any name it likes, so runs of a fork's branch do not count.
candidates() {   # $1 = artifact name; JSON on stdin
    python3 -c '
import json, sys
for a in json.load(sys.stdin)["artifacts"]:
    r = a.get("workflow_run") or {}
    if (a["name"] == sys.argv[1] and not a["expired"] and r.get("id")
            and r.get("repository_id") and r["repository_id"] == r.get("head_repository_id")):
        print(r["id"])' "$1" 2>/dev/null
}

# One of ours, and from the workflow that runs the full set.
run_ok() {
    python3 -c '
import json, sys
r = json.load(sys.stdin)
sys.exit(not (r["path"].split("@")[0] == ".github/workflows/test.yml"
              and r["event"] in ("pull_request", "push", "workflow_dispatch")))' 2>/dev/null
}

# The JOBS, not the run: the run-level status has been seen wrong both ways.
jobs_ok() {
    python3 -c '
import json, sys
d = json.load(sys.stdin); jobs = d["jobs"]
done = {j["name"]: j["conclusion"] for j in jobs}
ok = (len(jobs) == d["total_count"] and done.get("verdict") == "success"
      # coverage is advisory and may fail, but it must have finished
      and all(c == "success" or (c == "skipped" and n == "matrix-table")
              or (c == "failure" and n == "coverage") for n, c in done.items()))
sys.exit(not ok)' 2>/dev/null
}

find_run() {   # $1 = tree
    local name="tested-tree-$1" id
    [[ "$1" =~ ^[0-9a-f]{40}$ ]] || return 0
    for id in $(api "actions/artifacts?name=$name&per_page=20" | candidates "$name"); do
        api "actions/runs/$id" | run_ok || continue
        api "actions/runs/$id/jobs?per_page=100" | jobs_ok || continue
        echo "$id"; return 0
    done
    return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    find_run "$(git rev-parse 'HEAD^{tree}' 2>/dev/null)"
    exit 0
fi
