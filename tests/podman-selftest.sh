#!/usr/bin/env bash
# shellcheck disable=SC2034  # variables set here are read by the sourced functions
#
# Podman support, the parts that are text: both shapes of `podman network
# inspect`, which ports existing rules would open, which FORWARD order is wrong,
# and what the generated blocks hold. The live half is tests/leg-podman.sh.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
TOOL="${TOOL:-$REPO/ufw-containers}"
eval "$(grep -E '^(PODMAN_(BEGIN|END|CHAIN)|MARK_(BEGIN|END|UNSUP)|MARK_BEGIN_RE|MARK_END_RE|VERSION)=' "$TOOL")"
for f in podman_networks query_podman_networks podman_subnets podman_would_open podman_above_docker podman_stanza \
         podman_stanza_subnets podman_rootless_ports stanza stanza_subnets; do
    # shellcheck disable=SC1090
    source <(sed -n "/^$f() {/,/^}/p" "$TOOL")
    declare -F "$f" >/dev/null || { echo "FAIL  $f is not in the tool"; exit 1; }
done
fail=0
is() {   # label, wanted, got
    if [ "$2" = "$3" ]; then echo "ok    $1"
    else printf 'FAIL  %s\n  wanted: %s\n  got:    %s\n' "$1" "$2" "$3"; fail=1; fi
}
flat() { paste -sd' ' -; }

# ── which engines ──────────────────────────────────────────────────────────
# In a subshell with only the PATH it names: a `docker` that is not there, one
# that is, and podman-docker's. Asked twice, because install does.
B="$(mktemp -d)"; ln -s "$(type -P grep)" "$(type -P id)" "$(type -P bash)" "$B/"
engines() { (
    # shellcheck disable=SC1090
    source <(sed -n '/^detect_engines() {/,/^}/p' "$TOOL")
    query_podman_networks() { :; }
    PATH="$B"; hash -r; detect_engines; detect_engines; echo "$HAVE_DOCKER" ); }
is "no docker, asked twice" 0 "$(engines)"
printf '#!%s\necho "Docker version 29.1.3"\n' "$B/bash" > "$B/docker"; chmod +x "$B/docker"
is "docker" 1 "$(engines)"
printf '#!%s\necho "podman version 4.3.1"\n' "$B/bash" > "$B/docker"
is "podman-docker is not Docker" 0 "$(engines)"
rm -rf "$B"

# ── networks ───────────────────────────────────────────────────────────────
HAVE_PODMAN=1; HAVE_DOCKER=1; JSON=""
ufw_python() { echo python3; }
asked() { PODMAN_NETS="$(query_podman_networks)"; "$@"; }   # as detect_engines does
podman() { case "$*" in "network ls -q") echo net ;; "network inspect net") printf '%s' "$JSON" ;; *) return 1 ;; esac; }
JSON='[{"name":"podman","driver":"bridge","subnets":[{"subnet":"10.88.0.0/16"},{"subnet":"fd00:88::/64"}]},
       {"name":"lan","driver":"macvlan","subnets":[{"subnet":"192.0.2.0/24"}]}]'
is "netavark: v4 bridge only" "10.88.0.0/16" "$(asked podman_subnets 4 | flat)"
is "netavark: v6" "fd00:88::/64" "$(asked podman_subnets 6 | flat)"
CNI='[{"cniVersion":"0.4.0","name":"podman","plugins":[{"type":"bridge","ipam":{"ranges":[[{"subnet":"10.88.0.0/16"}],[{"subnet":"fd00:88::/64"}]]}},{"type":"portmap"}]}]'
NETAVARK="$JSON"; JSON="$CNI"
is "CNI (Podman 3): v4" "10.88.0.0/16" "$(asked podman_subnets 4 | flat)"
is "CNI (Podman 3): v6" "fd00:88::/64" "$(asked podman_subnets 6 | flat)"
JSON="not json"; is "unreadable answer gives nothing" "" "$(asked podman_subnets 4)"
HAVE_PODMAN=0; JSON="$NETAVARK"; is "not root: nothing" "" "$(asked podman_subnets 4)"; HAVE_PODMAN=1
PODMAN_NETS="$(query_podman_networks)"
podman() { echo "podman was asked again" >&2; return 1; }
is "the answer is kept, not asked for again" "10.88.0.0/16" "$(podman_subnets 4 2>&1)"

# ── what existing rules would open ─────────────────────────────────────────
podman_ports() { printf '%s\n' 'web|8080|80|tcp' 'dns|5300|53|udp'; }
RULES=""; iptables() { printf '%s\n' "$RULES"; }
opens() { RULES="$1"; podman_would_open | cut -d'|' -f1 | flat; }
is "rule for the container port" "web" "$(opens '-A ufw-user-input -p tcp -m tcp --dport 80 -j ACCEPT')"
is "rule for the PUBLISHED port opens nothing" "" "$(opens '-A ufw-user-input -p tcp -m tcp --dport 8080 -j ACCEPT')"
is "wrong protocol" "" "$(opens '-A ufw-user-input -p udp -m udp --dport 80 -j ACCEPT')"
is "a list and a range" "web dns" "$(opens '-A ufw-user-input -p tcp -m multiport --dports 22,70:90 -j ACCEPT
-A ufw-user-input -p udp -m multiport --dports 53 -j ACCEPT')"
is "an interface rule with no port" "web dns" "$(opens '-A ufw-user-input -i wg0 -j ACCEPT')"
is "a deny opens nothing" "" "$(opens '-A ufw-user-input -p tcp -m tcp --dport 80 -j DROP')"
is "a limit rule" "web" "$(opens '-A ufw-user-input -p tcp -m tcp --dport 80 -j ufw-user-limit-accept')"
is "iptables 1.8.2 prints a number" "web" "$(opens '-A ufw-user-input -p 6 -m tcp --dport 80 -j ACCEPT')"

# ── order in FORWARD ───────────────────────────────────────────────────────
above() { RULES="$1"; if podman_above_docker iptables; then echo above; else echo fine; fi; }
N='-A FORWARD -m comment --comment "netavark firewall plugin rules" -j NETAVARK_FORWARD'
C='-A FORWARD -m comment --comment "CNI firewall plugin rules" -j CNI-FORWARD'
D='-A FORWARD -j DOCKER-USER'
is "netavark above" above "$(above "$N
$D")"
is "CNI above" above "$(above "$C
$D")"
is "below" fine "$(above "$D
$N")"
is "Docker only" fine "$(above "$D")"

# ── the blocks ─────────────────────────────────────────────────────────────
subnets() { [ "$1" = 4 ] && echo 172.17.0.0/16; }
podman_forward_chain() { echo "NETAVARK_FORWARD|netavark firewall plugin rules"; }
ufw_logging_on() { true; }
UNSUP_MARK=""
PODMAN_WIRE=1; PODMAN_PLAIN=0
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
podman_stanza 4 > "$T/no"; PODMAN_PLAIN=1; podman_stanza 4 > "$T/yes"; stanza 4 > "$T/docker"
is "plain rules are off until confirmed" 0 "$(grep -c -- '-j ufw-user-input' "$T/no")"
is "...and on after" 1 "$(grep -c -- '-j ufw-user-input' "$T/yes")"
is "route rules apply either way" "1 1" "$(grep -c -- '-j ufw-user-forward' "$T/no") $(grep -c -- '-j ufw-user-forward' "$T/yes")"
is "ends in a drop" "-A ufw-containers-podman -j DROP" "$(grep -- '^-A ufw-containers-podman' "$T/yes" | tail -1)"
is "the two blocks do not match each other's markers" "0 0" \
    "$(grep -c "$MARK_BEGIN_RE" "$T/yes") $(grep -cx "$PODMAN_BEGIN" "$T/docker")"
is "covered subnets are read back" "10.88.0.0/16" "$(podman_stanza_subnets "$T/yes")"
is "Docker's list leaves Podman's out" "172.17.0.0/16" "$(stanza_subnets "$T/docker" | flat)"
is "Podman is judged before Docker's own exemption" "podman" \
    "$(awk '/-j ufw-containers-podman/{print "podman"; exit} /-s 172.17/{print "docker"; exit}' "$T/docker")"
for b in yes docker; do
    is "$b: declares every chain it jumps to, or ufw's own file does" "" "$(awk '
        /^:/ { have[substr($1,2)] = 1 }
        /^-A/ { for (i = 1; i < NF; i++) if ($i == "-j") want[$(i+1)] = 1; want[$2] = 1 }
        END { for (c in want) if (!(c in have) && c !~ /^(RETURN|DROP|LOG|ACCEPT|ufw-after-forward)$/) print c }' "$T/$b")"
done
PODMAN_WIRE=0
is "not wiring Podman writes no block" "" "$(podman_stanza 4)"
is "...and no jump in Docker's" 0 "$(stanza 4 | grep -c podman)"

# ── an operator's own before.init ──────────────────────────────────────────
for f in hook_handles_podman plan_podman; do
    # shellcheck disable=SC1090
    source <(sed -n "/^$f() {/,/^}/p" "$TOOL")
done
warn() { echo "warn: $*"; }; say() { :; }; ok() { :; }; head_() { :; }
podman_proven() { true; }; ufw_default_routed() { echo deny; }; podman_plain_confirmed() { false; }
BEFORE_INIT="$T/hook"
wires() { hook_kind() { echo "$KIND"; }; plan_podman 1 "" 0 >"$T/said"; echo "$PODMAN_WIRE"; }
echo 'iptables -F DOCKER-USER' > "$BEFORE_INIT"
KIND=merged; is "their hook without the Podman part: left alone" 0 "$(wires)"
is "...and told so" 1 "$(grep -c 'is left alone' "$T/said")"
KIND=stock;  is "a stock hook: wired" 1 "$(wires)"
KIND=ours;   is "our hook: wired" 1 "$(wires)"
echo '"$ipt" -F ufw-containers-podman' >> "$BEFORE_INIT"
KIND=merged; is "their hook with the Podman part: wired" 1 "$(wires)"

# ── rootless ports ─────────────────────────────────────────────────────────
ps() { echo alice; }
SS='tcp LISTEN 0 4096 *:8080 *:* users:(("rootlessport",pid=10,fd=10))
tcp LISTEN 0 128 0.0.0.0:9090 0.0.0.0:* users:(("pasta.avx2",pid=11,fd=6))
tcp LISTEN 0 128 127.0.0.1:7000 0.0.0.0:* users:(("pasta.avx2",pid=11,fd=7))
tcp LISTEN 0 4096 *:8443 *:* users:(("exe",pid=20,fd=12))
tcp LISTEN 0 4096 *:9443 *:* users:(("exe",pid=21,fd=12))
tcp LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=12,fd=3))'
ss() { printf '%s\n' "$SS"; }
proxy_args() { [ "$1" = 20 ] && echo containers-rootlessport || echo /proc/self/exe; }
is "rootlessport under both its names and pasta; not loopback, sshd or some other exe" "8080/tcp|alice 8443/tcp|alice 9090/tcp|alice" "$(podman_rootless_ports | flat)"

[ "$fail" -eq 0 ] && echo "podman selftest: all good"
exit $fail
