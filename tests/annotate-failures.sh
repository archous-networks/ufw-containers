#!/usr/bin/env bash
# tests/annotate-failures.sh <log>
#
# Print each failing test, with the lines bats put under it, as a GitHub error
# annotation. Logs need a GitHub login to read; annotations do not, and they
# show on the run's summary page. GitHub keeps ten per step.
set -uo pipefail
[ -r "${1:?usage: annotate-failures.sh <log>}" ] || exit 0
sed 's/\x1b\[[0-9;]*m//g; s/\r$//' "$1" | awk '
    function flush() { if (t != "" && n++ < 10) print "::error title=" t "::" b; t = b = "" }
    /^not ok [0-9]/ { flush(); t = $0; gsub(/%/, "%25", t); gsub(/:/, "%3A", t); gsub(/,/, "%2C", t); next }
    t != "" && /^#/ { l = $0; gsub(/%/, "%25", l); if (k[t]++ < 12) b = b l "%0A"; next }
    { flush() }
    END { flush() }'
