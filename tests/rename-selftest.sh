#!/usr/bin/env bash
#
# Moving a host from the old name, ufw-docker, to ufw-containers: what counts
# as OURS, and is somebody else's file ever touched?
#
# chaifeng/ufw-docker installs to the same path we used to, so "a file called
# ufw-docker exists" is not evidence. Uses the real 1.0.1 release as the old
# binary. Runs against temp files: no root, no systemd, no firewall.
#
#   tests/rename-selftest.sh [path/to/ufw-containers]
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="${1:-$REPO/ufw-containers}"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

"$REPO/tests/prev-revision.sh" legacy > "$TMP/v1" || { echo "NOT OK  cannot read 1.0.1"; exit 1; }

# shellcheck disable=SC1090
source <(sed -n '/^OLD_BIN=/,/^has_stanza() {/p' "$TOOL"
         sed -n '/^strip_stanza() {/p; /^VERSION=/p' "$TOOL"
         sed -n '/^hook_kind() {/,/^}/p' "$TOOL"
         sed -n '/^old_name_leftovers() {/,/^remove_old_selfheal() {/p' "$TOOL" | sed '$d')
for f in has_stanza strip_stanza hook_kind old_name_leftovers old_binary_is_ours old_binary_is_stub retire_old_binary; do
    declare -F "$f" >/dev/null || { echo "NOT OK  $f is not defined in $TOOL"; exit 1; }
done
say() { :; }; ok() { :; }; warn() { :; }

OLD_BIN="$TMP/sbin/ufw-docker"; NEW_BIN="$TMP/sbin/ufw-containers"
AFTER4="$TMP/after.rules"; AFTER6="$TMP/after6.rules"
BEFORE_INIT="$TMP/before.init"; BEFORE_INIT_STOCK="$TMP/stock"
fail=0
is() { if [ "$2" = "$3" ]; then printf 'ok  %s\n' "$1"; else printf 'NOT OK  %s: expected %s, got %s\n' "$1" "$2" "$3"; fail=1; fi; }
yn() { if "$@"; then echo yes; else echo no; fi; }
reset() { rm -rf "$TMP/sbin"; mkdir -p "$TMP/sbin"; }
# retire_old_binary copies the running script; here that is the tool.
retire() { bash -c "$(declare -p OLD_BIN NEW_BIN OLD_SELFHEAL_UNIT VERSION); $(declare -f old_binary_is_ours old_binary_is_stub retire_old_binary); say() { :; }; ok() { :; }; warn() { :; }; retire_old_binary" "$1"; }

# ── the binary ─────────────────────────────────────────────────────────────
reset; cp "$TMP/v1" "$OLD_BIN"
is "1.0.1 is recognised as ours" yes "$(yn old_binary_is_ours)"
retire "$TOOL"
is "upgrade puts the new binary in place" same "$(cmp -s "$TOOL" "$NEW_BIN" && echo same || echo different)"
is "the old name is now only a signpost" yes "$(yn old_binary_is_stub)"
out="$("$OLD_BIN" status 2>&1)"; rc=$?
is "the signpost fails, so cron notices" 1 "$rc"
is "the signpost names the new command" yes "$(case "$out" in *"ufw-containers status"*) echo yes ;; *) echo no ;; esac)"
before="$(cksum < "$OLD_BIN")"; retire "$TOOL"
is "a second install leaves the signpost alone" "$before" "$(cksum < "$OLD_BIN")"

reset; cp "$TOOL" "$OLD_BIN"; chmod 0755 "$OLD_BIN"
retire "$OLD_BIN"
is "the new tool downloaded under the old name moves itself" same "$(cmp -s "$TOOL" "$NEW_BIN" && echo same || echo different)"
is "...and leaves the signpost" yes "$(yn old_binary_is_stub)"

reset; cp "$TMP/v1" "$OLD_BIN"; printf '#!/bin/sh\n# operator copy\n' > "$NEW_BIN"; chmod 0755 "$NEW_BIN"
before="$(cksum < "$NEW_BIN")"; retire "$TOOL"
is "an existing new binary is not overwritten" "$before" "$(cksum < "$NEW_BIN")"

reset; printf '#!/bin/bash\n# https://github.com/chaifeng/ufw-docker\nufw_docker_agent=ufw-docker-agent\n' > "$OLD_BIN"
before="$(cksum < "$OLD_BIN")"
is "the other project's ufw-docker is not ours" no "$(yn old_binary_is_ours)"
retire "$TOOL"
is "the other project's ufw-docker is not touched" "$before" "$(cksum < "$OLD_BIN")"

reset; cp "$TMP/v1" "$TMP/elsewhere"; ln -s "$TMP/elsewhere" "$OLD_BIN"; retire "$TOOL"
is "a symlink is left alone" yes "$(yn test -L "$OLD_BIN")"

reset; cp "$TMP/v1" "$OLD_BIN"; retire bash
is "run from a pipe: the old binary is kept" no "$(yn old_binary_is_stub)"

# ── the stanza and the hook ────────────────────────────────────────────────
for m in DOCKER-UFW UFW-CONTAINERS; do
    printf 'keep-before\n# BEGIN %s\n*filter\nCOMMIT\n# END %s\nkeep-after\n' "$m" "$m" > "$AFTER4"
    is "$m stanza found" yes "$(yn has_stanza "$AFTER4")"
    strip_stanza "$AFTER4"
    is "$m stanza stripped, the rest kept" "keep-before keep-after" "$(paste -sd' ' "$AFTER4")"
done
printf '# BEGIN UFW AND DOCKER\n*filter\nCOMMIT\n# END UFW AND DOCKER\n' > "$AFTER4"
is "the other project's stanza is not ours" no "$(yn has_stanza "$AFTER4")"

printf '#!/bin/sh\n# ufw template\n' > "$BEFORE_INIT_STOCK"
for n in ufw-docker ufw-containers; do
    printf '#!/bin/sh\n# Managed by %s.\n' "$n" > "$BEFORE_INIT"
    is "a hook written by $n is ours" ours "$(hook_kind)"
done

# ── what --dry-run reports ─────────────────────────────────────────────────
reset; rm -f "$AFTER4" "$AFTER6"; OLD_SELFHEAL_UNIT_REAL="$OLD_SELFHEAL_UNIT"
OLD_SELFHEAL_UNIT="$TMP/old.service"
is "nothing old: nothing listed" "" "$(old_name_leftovers)"
touch "$OLD_SELFHEAL_UNIT"; printf '# BEGIN DOCKER-UFW\n' | tee "$AFTER4" > "$AFTER6"
printf '# Managed by ufw-docker.\n' > "$BEFORE_INIT"
is "old unit, both stanzas and hook listed" 4 "$(old_name_leftovers | wc -l)"
OLD_SELFHEAL_UNIT="$OLD_SELFHEAL_UNIT_REAL"; cp "$TMP/v1" "$OLD_BIN"
is "old binary listed" yes "$(case "$(old_name_leftovers)" in *"$OLD_BIN"*) echo yes ;; *) echo no ;; esac)"

[ "$fail" -eq 0 ] && echo "ok  rename self-test: 1.x is moved, other people's files are not" || echo FAILED
exit $fail
