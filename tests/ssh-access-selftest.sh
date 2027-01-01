#!/usr/bin/env bash
#
# Everything that DECIDES something from the SSH matcher: which port sshd is
# on, whether ufw permits it, whether a boot went wrong, and what rescue puts
# into INPUT. ssh-detect-selftest.sh covers the matcher itself.
#
# Pure logic: iptables, systemctl, sshd and ss are all shell stubs here, so no
# firewall is touched and no root is needed. That matters for more than speed:
# the interesting hosts (interface-only SSH, no SSH rule, allow-then-deny) are
# exactly the ones a live test must not turn its own host into.
#
#   tests/ssh-access-selftest.sh [path/to/ufw-containers]
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="${1:-$REPO/ufw-containers}"
for f in detect_ssh_ports ssh_rules_in ssh_permits_in ssh_access ufw_rules_lost replay_ssh unreplay_ssh; do
    # shellcheck disable=SC1090
    source <(sed -n "/^$f() {/,/^}/p" "$TOOL")
    declare -F "$f" >/dev/null || { echo "NOT OK  $f is not defined in $TOOL"; exit 1; }
done

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
USER4="$TMP/user.rules"
fail=0
is() {   # $1 = name, $2 = expected, $3 = got
    if [ "$2" = "$3" ]; then printf 'ok  %s\n' "$1"; return; fi
    printf 'NOT OK  %s\n  expected:\n%s\n  got:\n%s\n' "$1" "$2" "$3"; fail=1
}

# ── the stubs ──────────────────────────────────────────────────────────────
ACTIVE=""; LISTEN=""; SSHD_PORT=""; SS_OUT=""
systemctl() {
    case "$1" in
        is-active) case " $ACTIVE " in *" $3 "*) return 0 ;; *) return 3 ;; esac ;;
        # Real systemd answers `show` for INACTIVE sockets too.
        show) [ "$2" = ssh.socket ] && printf '%s\n' "$LISTEN" ;;
    esac
}
sshd() { [ -n "$SSHD_PORT" ] && printf 'port %s\n' "$SSHD_PORT"; }
ss()   { printf '%s\n' "$SS_OUT"; }
# INPUT as an ordered list, one rule per line; ufw-user-input is a fixed file.
: > "$TMP/INPUT"; : > "$TMP/live"
iptables() {
    local op="$1" chain="$2"; shift 2
    case "$op $chain" in
        "-S ufw-user-input") echo "-N ufw-user-input"; cat "$TMP/live" ;;
        "-I INPUT") local n="$1"; shift
            awk -v n="$n" -v r="$*" 'NR==n{print r; d=1} {print} END{if(!d)print r}' \
                "$TMP/INPUT" > "$TMP/i" && mv "$TMP/i" "$TMP/INPUT" ;;
        "-D INPUT") grep -qxF -- "$*" "$TMP/INPUT" || return 1
            awk -v r="$*" '!d && $0==r{d=1; next} {print}' "$TMP/INPUT" > "$TMP/i" && mv "$TMP/i" "$TMP/INPUT" ;;
    esac
}

# ── which port ─────────────────────────────────────────────────────────────
src() { SSH_PORTS=""; SSH_SRC=""; detect_ssh_ports; echo "$(echo "$SSH_PORTS" | tr '\n' ' ')/ $SSH_SRC"; }
is "nothing answers: 22, and it SAYS it is a guess"   "22 / GUESS"     "$(src)"
SS_OUT='LISTEN 0 128 0.0.0.0:2200 0.0.0.0:* users:(("sshd",pid=1,fd=3))'
is "listening sockets"                               "2200 / listening sockets" "$(src)"
SSHD_PORT=2222
is "sshd -T"                                         "2222 / sshd -T" "$(src)"
LISTEN='Listen=[::]:22 (Stream)'
is "an INACTIVE ssh.socket is not believed"          "2222 / sshd -T" "$(src)"
ACTIVE=ssh.socket; LISTEN=$'Listen=0.0.0.0:2022 (Stream)\nListen=[::]:2022 (Stream)'
is "an active ssh.socket wins (Listen=)"             "2022 / systemd socket activation" "$(src)"
LISTEN='ListenStream=2022'
is "older systemd's spelling (ListenStream=)"        "2022 / systemd socket activation" "$(src)"
# The bug was the CALLERS: SSH_SRC set inside $(...) never reaches the parent.
is "no caller runs detect_ssh_ports in a subshell"   "" \
    "$(grep -nE '^[^#]*(\$\(|`)detect_ssh_ports' "$TOOL")"
ACTIVE=""; LISTEN=""

# ── is SSH permitted, and did ufw load its rules ───────────────────────────
host() {   # $1 = name, $2 = port, $3 = live, $4 = on disk, $5 = access, $6 = lost?
    SSHD_PORT="$2"; printf '%s' "${3:+$3$'\n'}" > "$TMP/live"; printf '%s' "${4:+$4$'\n'}" > "$USER4"
    detect_ssh_ports
    is "$1: access" "$5" "$(ssh_access)"
    is "$1: rescue at boot?" "$6" "$(ufw_rules_lost && echo yes || echo no)"
}
A22='-A ufw-user-input -p tcp --dport 22 -j ACCEPT'
A2222='-A ufw-user-input -p tcp --dport 2222 -j ACCEPT'
WG='-A ufw-user-input -i wg0 -j ACCEPT'
WEB='-A ufw-user-input -p tcp --dport 443 -j ACCEPT'
host "ordinary host"              22   "$A22"   "$A22"   ok   no
host "sshd on 2222"               2222 "$A2222" "$A2222" ok   no
# These two are the bug: healthy hosts that were sent to rescue.
host "SSH by interface only"      22   "$WG"    "$WG"    ok   no
host "no SSH rule, on purpose"    22   "$WEB"   "$WEB"   none no
host "no rules at all"            22   ""       ""       none no
# And these must still fire.
host "half-built: nothing loaded" 22   ""       "$A22"   lost yes
host "interface host, half-built" 22   ""       "$WG"    lost yes
host "no-SSH host, half-built"    22   ""       "$WEB"   none yes
host "SSH rule alone missing"     22   "$WEB"   "$A22"$'\n'"$WEB" lost yes

# ── what rescue puts into INPUT ────────────────────────────────────────────
EST='-p tcp --dport 22 -m conntrack --ctstate ESTABLISHED -j ACCEPT'
# INSERTED and POS are read and written by the tool functions loaded above.
# shellcheck disable=SC2034
replay() {   # rules on stdin -> INPUT afterwards, above one pre-existing rule
    cat > "$USER4"; echo "-j ufw-before-input" > "$TMP/INPUT"; INSERTED=""; POS=1
    replay_ssh 22 "$(ssh_rules_in "$USER4" 22)"
    cat "$TMP/INPUT"
}
ORDERED='-A ufw-user-input -s 203.0.113.9 -j DROP
-A ufw-user-input -p tcp --dport 22 -s 198.51.100.7 -j ACCEPT
-A ufw-user-input -p tcp --dport 443 -j ACCEPT
-A ufw-user-input -p tcp --dport 22 -j DROP'
is "replay keeps ORDER, denies included, live sessions first" "$EST
-s 203.0.113.9 -j DROP
-p tcp --dport 22 -s 198.51.100.7 -j ACCEPT
-p tcp --dport 22 -j DROP
-j ufw-before-input" "$(replay <<< "$ORDERED")"

is "ufw limit is replayed without referencing ufw's chains" "$EST
-p tcp --dport 22 -j ACCEPT
-j ufw-before-input" "$(replay <<'R'
-A ufw-user-input -p tcp --dport 22 -m conntrack --ctstate NEW -m recent --set
-A ufw-user-input -p tcp --dport 22 -m conntrack --ctstate NEW -m recent --update --seconds 30 --hitcount 6 -j ufw-user-limit
-A ufw-user-input -p tcp --dport 22 -j ufw-user-limit-accept
R
)"

replay <<< "$ORDERED" >/dev/null; unreplay_ssh
is "un-replay leaves INPUT as it was" "-j ufw-before-input" "$(cat "$TMP/INPUT")"

[ "$fail" -eq 0 ] && echo "ok  ssh-access self-test: port, permission, boot repair and replay all correct" || echo FAILED
exit $fail
