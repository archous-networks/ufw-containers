#!/usr/bin/env bash
#
# Whose before.init is it, and can an operator who follows our instructions
# actually get past them?
#
# They could not: `install` refused a customised before.init, printed a snippet
# to add, and then refused the file with the snippet in it, forever. So this
# takes the snippet out of install's OWN OUTPUT, pastes it, and tries again --
# if the instructions and the check ever part company, this fails.
#
# Runs against temp files. Nothing here executes a hook or touches a firewall.
#
#   tests/before-init-selftest.sh [path/to/ufw-containers]
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="${1:-$REPO/ufw-containers}"
# Up to the next function, not to the first `}`: install_hook carries a whole
# script in a heredoc, which has a `}` in column one of its own.
# shellcheck disable=SC1090
source <(sed -n '/^hook_kind() {/,/^cmd_install() {/p' "$TOOL" | sed '$d')
for f in hook_kind install_hook; do
    declare -F "$f" >/dev/null || { echo "NOT OK  $f is not defined in $TOOL"; exit 1; }
done
say() { printf '  %s\n' "$*"; }; bad() { say "$@"; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
BEFORE_INIT="$TMP/before.init"; BEFORE_INIT_STOCK="$TMP/stock"
printf '#!/bin/sh\n# ufw template\n' > "$BEFORE_INIT_STOCK"
fail=0
is() { if [ "$2" = "$3" ]; then printf 'ok  %s\n' "$1"; else printf 'NOT OK  %s: expected %s, got %s\n' "$1" "$2" "$3"; fail=1; fi; }
try() { install_hook > "$TMP/out" 2>&1 && echo accepted || echo refused; }

is "no file" absent "$(hook_kind)"
is "no file: install writes ours" accepted "$(try)"
is "our own file" ours "$(hook_kind)"
is "re-install over our own" accepted "$(try)"
is "re-install does not back up OUR hook as the original" no \
    "$([ -e "$BEFORE_INIT.ufw-containers-backup" ] && echo yes || echo no)"

cp "$BEFORE_INIT_STOCK" "$BEFORE_INIT"
is "ufw's template" stock "$(hook_kind)"
is "ufw's template: replaced" accepted "$(try)"
is "ufw's template: kept as the original" same \
    "$(cmp -s "$BEFORE_INIT.ufw-containers-backup" "$BEFORE_INIT_STOCK" && echo same || echo different)"

printf '#!/bin/sh\n# operator hook\n' > "$BEFORE_INIT"; chmod 0750 "$BEFORE_INIT"
is "operator's file" custom "$(hook_kind)"
is "operator's file: refused" refused "$(try)"
# The snippet, exactly as printed.
sed -n '/for ipt in/,/^ *done$/p' "$TMP/out" > "$TMP/snippet"
is "a snippet was printed" yes "$([ -s "$TMP/snippet" ] && echo yes || echo no)"
cat "$TMP/snippet" >> "$BEFORE_INIT"
is "the result is valid shell" yes "$(sh -n "$BEFORE_INIT" && echo yes || echo no)"
before="$(cksum < "$BEFORE_INIT")"
is "with OUR snippet pasted in" merged "$(hook_kind)"
is "with our snippet: accepted" accepted "$(try)"
is "with our snippet: not modified" "$before" "$(cksum < "$BEFORE_INIT")"
chmod 0640 "$BEFORE_INIT"
is "not executable, so ufw would skip it: refused" refused "$(try)"

# Mentioning it is not doing it.
printf '#!/bin/sh\n# TODO ufw-containers: iptables -F DOCKER-USER\n' > "$BEFORE_INIT"
is "a commented-out flush does not count" custom "$(hook_kind)"

[ "$fail" -eq 0 ] && echo "ok  before-init self-test: the instructions satisfy the check" || echo FAILED
exit $fail
