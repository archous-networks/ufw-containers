#!/usr/bin/env bash
# Does `status` see the ports docker-proxy publishes over IPv6, and say the
# right thing about them?
#
# The input is text (`ss` and a process's arguments), and the cases that matter
# need several Docker versions or a host left open on purpose, so they are
# stubbed here. The live half, which rule really governs such a port, is in the
# bats suite: "IPv6: a published port with no v6 network is judged by its
# PUBLISHED port".
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
TOOL="${TOOL:-$REPO/ufw-containers}"
for f in v6_proxied_ports report_v6_proxied; do
    # shellcheck disable=SC1090
    source <(sed -n "/^$f() {/,/^}/p" "$TOOL")
    declare -F "$f" >/dev/null || { echo "FAIL  $f is not in the tool"; exit 1; }
done

fail=0
is() {   # label, wanted, got
    if [ "$2" = "$3" ]; then echo "ok    $1"
    else printf 'FAIL  %s\n  wanted: %s\n  got:    %s\n' "$1" "$2" "$3"; fail=1; fi
}

# ── what is listening ──────────────────────────────────────────────────────
SS=""
ss() { printf '%s\n' "$SS"; }
proxy_args() {   # $1 = pid
    case "$1" in
        10) echo "-proto tcp -host-ip 0.0.0.0 -host-port 8080 -container-ip 172.19.0.3 -container-port 80 -use-listen-fd" ;;
        11) echo "-proto tcp -host-ip :: -host-port 8080 -container-ip 172.19.0.3 -container-port 80 -use-listen-fd" ;;
        12) echo "-proto tcp -host-ip :: -host-port 5173 -container-ip 172.19.0.4 -container-port 5173" ;;
        13) echo "-proto udp -host-ip :: -host-port 53 -container-ip 172.19.0.5 -container-port 5353" ;;
        14) echo "-proto tcp -host-ip :: -host-port 9000 -container-ip fd00:dead:beef::2 -container-port 9000" ;;
        15) echo "-proto tcp -host-ip ::1 -host-port 7000 -container-ip 172.19.0.6 -container-port 7000" ;;
        16) echo "-proto tcp -host-ip 0.0.0.0 -host-port 6000 -container-ip 172.19.0.7 -container-port 6001" ;;
    esac
}
line() { printf '%s 0 4096 %s %s users:(("%s",pid=%s,fd=8))' "$1" "$2" "$3" "$4" "$5"; }
ports() { v6_proxied_ports | paste -sd' ' -; }

SS="$(line 'tcp LISTEN' 0.0.0.0:8080 '0.0.0.0:*' docker-proxy 10)"
is "a v4 listener is not v6" "" "$(ports)"
SS="$SS
$(line 'tcp LISTEN' '[::]:8080' '[::]:*' docker-proxy 11)
$(line 'tcp LISTEN' '[::]:5173' '[::]:*' docker-proxy 12)"
is "published and container port" "8080/tcp|80 5173/tcp|5173" "$(ports | tr ' ' '\n' | sort -r | paste -sd' ' -)"
SS="$(line 'udp UNCONN' '[::]:53' '[::]:*' docker-proxy 13)"
is "udp" "53/udp|5353" "$(ports)"
SS="$SS
$(line 'tcp LISTEN' '[::]:53' '[::]:*' docker-proxy 13)"
is "tcp and udp on one port are two entries" "53/tcp|5353 53/udp|5353" "$(ports)"
SS="$(line 'tcp LISTEN' '[::]:9000' '[::]:*' docker-proxy 14)"
is "a container WITH a v6 address is DNATed, our stanza's business" "" "$(ports)"
SS="$(line 'tcp LISTEN' '[::1]:7000' '[::]:*' docker-proxy 15)"
is "loopback only is not reachable" "" "$(ports)"
SS="$(line 'tcp LISTEN' '*:6000' '*:*' docker-proxy 16)"
is "one dual-stack socket, as older Docker opens" "6000/tcp|6001" "$(ports)"
SS="$(line 'tcp LISTEN' '[::]:22' '[::]:*' sshd 11)"
is "somebody else's v6 listener" "" "$(ports)"
SS=""
is "nothing published" "" "$(ports)"

# ── what is said about it ──────────────────────────────────────────────────
SAID=""
st() { SAID="$1 $2|$3|${4:-}"; }
V6=yes; POLICY=deny
ufw_ipv6_enabled()     { [ "$V6" = yes ]; }
ufw_default_incoming() { echo "$POLICY"; }
verdict() { SAID=""; report_v6_proxied; echo "${SAID%%|*}"; }
says() { SAID=""; report_v6_proxied; case "$SAID" in *"$2"*) is "$1" yes yes ;; *) is "$1" "$2" "$SAID" ;; esac; }

is "nothing listening: nothing said" "" "$(verdict)"
SS="$(line 'tcp LISTEN' '[::]:8080' '[::]:*' docker-proxy 11)"
is "default deny: stated, not a fault" "proxied-v6 info" "$(verdict)"
says "  names the published port and the container port" "8080/tcp   (container port 80)"
POLICY=allow
is "default allow: a warning" "proxied-v6 warn" "$(verdict)"
says "  and says OPEN" "OPEN"
POLICY=""
is "policy unreadable: a warning, never an all-clear" "proxied-v6 warn" "$(verdict)"
V6=no POLICY=allow
is "IPV6=no: ufw drops all v6" "proxied-v6 info" "$(verdict)"
says "  and says so" "IPV6=no"

[ "$fail" -eq 0 ] && echo "ok    v6-proxy self-test" || echo FAILED
exit "$fail"
