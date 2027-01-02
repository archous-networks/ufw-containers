#!/usr/bin/env bash
# The checks podman-leg.sh runs inside its container.   <both|alone> <main|afterboot>
# It changes the firewall of wherever it runs, hence the container check.
#
# Every "blocked" here has an "open" beside it for the same port: a container
# that failed to start looks exactly like one that is firewalled.
set -uo pipefail
MODE="${1:?both|alone}"; PHASE="${2:?main|afterboot}"
[ "${container:-}" = docker ] || { echo "not in a leg container; refusing" >&2; exit 2; }
T=/usr/local/sbin/ufw-containers; IMG=python:3-alpine; H=10.97.0.1
rc=0
pass() { echo "pass  $*"; }
fail() { echo "FAIL  $*"; rc=1; }
skip() { echo "SKIP  $*"; }
say() { printf '\n-- %s\n' "$*"; }
is() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (wanted $2, got $3)"; fi; }
ns() { ip netns exec probe "$@"; }
code() { local c; c="$(ns curl -gs -o /dev/null -w '%{http_code}' --max-time 3 "$1")"; echo "${c:-000}"; }
out() { code "http://$H:$1/"; }
inp() { podman exec c1 wget -q -O /dev/null -T 3 "$1" 2>/dev/null && echo yes || echo no; }
ind() { docker exec d1 wget -q -O /dev/null -T 3 "$1" 2>/dev/null && echo yes || echo no; }
WEB=(python3 -m http.server 80 --bind ::)
pod_up() { podman rm -f c1 >/dev/null 2>&1; podman run -d --name c1 -p 18080:80 $IMG "${WEB[@]}" >/dev/null || fail "podman container did not start"; sleep 2; }
# `|| true`: the exit status is about other checks too. Match the line's key.
key() { $T status --json 2>/dev/null | python3 -c '
import json,sys
print(" ".join(c["level"] for c in json.load(sys.stdin)["checks"] if c["key"] == sys.argv[1]))' "$1"; }
healthy() {
    is "$1: ufw active, chains complete, SSH rule live" "1 1 1" \
        "$(ufw status | grep -c 'Status: active') $([ "$(iptables -S | grep -cE '^-N ufw.*logging')" -ge 9 ] && echo 1) $(iptables -S ufw-user-input | grep -c 'dport 22 ')"
}
cross() {   # label, wanted podman->docker, wanted docker->podman
    [ "$MODE" = both ] || return 0
    is "$1: podman->docker docker->podman" "$2 $3" "$(inp http://$H:18090/) $(ind http://$H:18080/)"
}
net_up() {
    ip netns add probe; ip link add pr-h type veth peer name pr-n; ip link set pr-n netns probe
    ip addr add $H/24 dev pr-h; ip addr add fd00:97::1/64 dev pr-h nodad; ip link set pr-h up
    ip -n probe addr add 10.97.0.2/24 dev pr-n; ip -n probe addr add fd00:97::2/64 dev pr-n nodad
    ip -n probe link set pr-n up; ip -n probe link set lo up
    ip -n probe route add default via $H; ip -n probe -6 route add default via fd00:97::1
    sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
    ns python3 -m http.server 8000 --directory /etc/ufw >/dev/null 2>&1 &
    sleep 1
}
docker_up() {
    for _ in $(seq 30); do docker info >/dev/null 2>&1 && return 0; sleep 1; done
    echo "docker is not up: $(systemctl show docker -p Result -p NRestarts | paste -sd' ')"; return 1
}

net_up
if [ "$PHASE" = afterboot ]; then
    say "after an init boot"
    podman start c1 >/dev/null || fail "podman container did not start"; sleep 2
    if [ "$MODE" = both ]; then docker_up || fail "docker did not start"; sleep 2; fi
    journalctl -t ufw-containers-selfheal --no-pager 2>/dev/null | tail -3
    healthy "booted"; $T status >/tmp/st 2>&1; is "status is green" 0 $?
    [ "$(cat /tmp/st | grep -c NOT)" = 0 ] || cat /tmp/st
    is "closed without a rule" 000 "$(out 18080)"; cross "no rule" no no
    ufw allow 80/tcp >/dev/null; is "plain allow, as confirmed before the boot" 200 "$(out 18080)"; cross "allow 80" yes yes
    ufw delete allow 80/tcp >/dev/null

    say "remove"
    $T remove --force >/tmp/o 2>&1; healthy "removed"
    is "no trace left" "0 0" "$(grep -c UFW-CONTAINERS /etc/ufw/after.rules) $(iptables -S | grep -c ufw-containers)"
    ufw allow 80/tcp >/dev/null; is "plain allow no longer applies" 000 "$(out 18080)"
    ufw route allow proto tcp to any port 80 >/dev/null; is "ufw's own route rule still does (control)" 200 "$(out 18080)"
    exit $rc
fi

say "setup ($MODE): $(. /etc/os-release; echo "$PRETTY_NAME"), $(podman --version), $(iptables --version)"
ufw --force reset >/dev/null; ufw allow 22/tcp >/dev/null; ufw --force enable >/dev/null
podman load -q -i /opt/img.tar >/dev/null || fail "podman load"; podman tag "$(podman images -q | head -1)" docker.io/library/$IMG 2>/dev/null
if [ "$MODE" = both ]; then
    docker_up || exit 1
    docker load -q -i /opt/img.tar >/dev/null
    docker run -d --restart=always --name d1 -p 18090:80 $IMG "${WEB[@]}" >/dev/null || fail "docker container"
fi
pod_up
ufw --force disable >/dev/null; is "control: ufw off, the port answers" 200 "$(out 18080)"; ufw --force enable >/dev/null
is "before: ufw's default closes it" 000 "$(out 18080)"
cross "before: neither is asked for a rule" yes yes
install -m 0755 /root/w/ufw-containers $T

say "install asks before plain rules apply"
ufw allow 80/tcp >/dev/null
FORCE=(); $T install --dry-run 2>&1 | grep 'would REFUSE\|not been proven' >/dev/null && { FORCE=(--unsupported --force); echo "note: not a listed platform; using --unsupported --force"; }
before="$(md5sum /etc/ufw/after.rules)"; $T install --dry-run "${FORCE[@]}" >/tmp/o 2>&1; is "--dry-run writes nothing" "$before" "$(md5sum /etc/ufw/after.rules)"
$T install "${FORCE[@]}" >/tmp/o 2>&1 || { fail "install rc"; cat /tmp/o; }
grep -A1 'c1: published 18080' /tmp/o | grep -- '--dport 80 ' >/dev/null && pass "it lists the port and the rule" || { fail "it did not list c1"; cat /tmp/o; }
healthy "installed"
is "plain allow does not open Podman yet" 000 "$(out 18080)"
[ "$MODE" = both ] && is "...and does open Docker" 200 "$(out 18090)"
ufw route allow proto tcp to any port 80 >/dev/null; is "a route rule opens it" 200 "$(out 18080)"
ufw route delete allow proto tcp to any port 80 >/dev/null
$T install --podman-plain-rules "${FORCE[@]}" >/tmp/o 2>&1 || fail "install --podman-plain-rules rc"
is "confirmed: plain allow opens it" 200 "$(out 18080)"
$T install "${FORCE[@]}" >/tmp/o 2>&1; is "the confirmation is remembered" 200 "$(out 18080)"
ufw delete allow 80/tcp >/dev/null; is "rule gone, closed again" 000 "$(out 18080)"
ufw allow 18080/tcp >/dev/null; is "the PUBLISHED port is not the one to name" 000 "$(out 18080)"; ufw delete allow 18080/tcp >/dev/null
$T status; is "status is green" 0 $?

say "each engine is an outsider to the other"
cross "no rule" no no
if [ "$MODE" = both ]; then
    DN="$(docker network inspect bridge --format '{{range .IPAM.Config}}{{.Subnet}} {{end}}' | tr ' ' '\n' | grep -v : | head -1)"; PN=10.88.0.0/16
    ufw route allow proto tcp from $PN to "$DN" port 80 >/dev/null; cross "route podman->docker" yes no
    ufw route delete allow proto tcp from $PN to "$DN" port 80 >/dev/null
    ufw route allow proto tcp from "$DN" to $PN port 80 >/dev/null; cross "route docker->podman" no yes
    ufw route delete allow proto tcp from "$DN" to $PN port 80 >/dev/null
fi

say "it survives"
ufw reload >/dev/null; ufw reload >/dev/null; healthy "two reloads"
pod_up; cross "container recreated" no no
podman network reload --all >/dev/null 2>&1; cross "podman network reload" no no
if [ "$MODE" = both ]; then
    systemctl reset-failed docker 2>/dev/null; systemctl restart docker || echo "restart: $(systemctl show docker -p Result)"
    docker_up || fail "docker did not come back"; sleep 2; cross "docker restarted" no no
fi
if [ "$MODE" = both ]; then
    # Podman up before Docker, and Docker started ONCE. Measuring this by hand
    # saw Docker fail its first start here; the limit on restarts is cleared
    # first, so a failure now is about the rules.
    systemctl stop docker.socket docker; pod_up; systemctl reset-failed docker docker.socket 2>/dev/null
    if systemctl start docker; then pass "docker starts with Podman already running"; else
        fail "docker did not start with Podman already running ($(systemctl show docker -p Result))"; journalctl -u docker --no-pager | tail -15; fi
    docker_up; sleep 2; cross "podman first" no no
fi
is "closed" 000 "$(out 18080)"; ufw allow 80/tcp >/dev/null; is "open with a rule" 200 "$(out 18080)"; cross "allow 80" yes yes
ufw delete allow 80/tcp >/dev/null

say "self-heal and status notice damage"
iptables -F ufw-containers-podman; is "emptied chain: status" bad "$(key podman)"
SELFHEAL_DELAY=0 $T selfheal; is "...repaired" ok "$(key podman)"
if [ "$MODE" = both ]; then
    j="$(iptables -S FORWARD | grep -E 'NETAVARK_FORWARD|CNI-FORWARD' | head -1)"
    eval "iptables ${j/-A FORWARD/-D FORWARD}"; eval "iptables ${j/-A FORWARD/-I FORWARD 1}"
    is "Podman's jump on top: status" bad "$(key podman-order)"
    SELFHEAL_DELAY=0 $T selfheal; is "...repaired" ok "$(key podman-order)"; cross "after the repair" no no
fi
healthy "after repairs"

say "a new network, IPv4 and IPv6"
# Podman 3 takes one subnet; --ipv6 with its own subnet is the form both know.
podman network create --ipv6 --subnet fd00:89::/64 six >/dev/null || fail "could not create a v6 network"
podman network create --subnet 10.89.7.0/24 four >/dev/null || fail "could not create a v4 network"
# Ubuntu 22.04 ships a Podman that writes CNI 1.0.0 files and plugins that only
# read 0.4.0, so there no created network works until the version is edited.
sed -i 's/"cniVersion": "1.0.0"/"cniVersion": "0.4.0"/' /etc/cni/net.d/*.conflist 2>/dev/null
is "status reports the uncovered networks" bad "$(key podman-subnet-drift)"
$T install "${FORCE[@]}" >/tmp/o 2>&1; is "install covers them" ok "$(key podman-subnet-drift)"
podman run -d --name c4 --network four -p 18084:80 $IMG "${WEB[@]}" >/dev/null || fail "c4"
podman run -d --name c6 --network six $IMG "${WEB[@]}" >/dev/null || fail "c6"; sleep 2
ip6="$(podman inspect c6 --format '{{range .NetworkSettings.Networks}}{{.GlobalIPv6Address}}{{end}}')"
is "closed, v4 and v6" "000 000" "$(out 18084) $(code "http://[$ip6]/")"
ufw allow 80/tcp >/dev/null; is "open with a rule, v4 and v6" "200 200" "$(out 18084) $(code "http://[$ip6]/")"
ufw delete allow 80/tcp >/dev/null

say "a pod"
pod() {   # extra arguments for `pod create`
    podman pod rm -f p1 >/dev/null 2>&1
    podman pod create "$@" --name p1 -p 18085:80 >/tmp/o 2>&1 && podman run -d --pod p1 --name cp $IMG "${WEB[@]}" >/tmp/o 2>&1
}
# In a nested container systemd often refuses the pod its own cgroup, which has
# nothing to do with its network. Podman 4 can do without one.
if pod || pod --share-parent=false; then
    sleep 2; is "closed" 000 "$(out 18085)"; ufw allow 80/tcp >/dev/null; is "open with a rule" 200 "$(out 18085)"
    $T containers | grep 18085 >/dev/null && pass "its port is listed" || fail "its port is not listed"
    ufw delete allow 80/tcp >/dev/null
else skip "pod did not start: $(tr "\n" " " < /tmp/o | cut -c1-600)"; fi

say "outbound"
if [ "$(inp http://10.97.0.2:8000/)" = yes ]; then
    pass "a Podman container reaches the outside"; is "status does not claim otherwise" "" "$(key podman-outbound)"
else
    is "blocked by ufw, and status says so" warn "$(key podman-outbound)"
    br="$($T status 2>/dev/null | sed -nE 's/.*route allow in on ([^ ]+) out on.*/\1/p' | head -1)"
    ufw route allow in on "$br" out on pr-h >/dev/null; is "the rule it prints opens it" yes "$(inp http://10.97.0.2:8000/)"
    cross "and does not open Docker" no no
    ufw route delete allow in on "$br" out on pr-h >/dev/null
fi

say "rootless"
useradd -m -u 4321 user 2>/dev/null; grep '^user:' /etc/subuid >/dev/null || { echo user:500000:65536 >> /etc/subuid; echo user:500000:65536 >> /etc/subgid; }
mkdir -p /run/user/4321; chown user /run/user/4321; chmod 644 /opt/img.tar
rlp() { (cd /home/user && sudo -u user env -i PATH="$PATH" HOME=/home/user XDG_RUNTIME_DIR=/run/user/4321 podman --runtime crun --cgroup-manager=cgroupfs "$@"); }
rlp load -q -i /opt/img.tar >/tmp/o 2>&1; rlp run -d --cgroups=disabled --name r1 -p 18081:80 $IMG "${WEB[@]}" >/tmp/o 2>&1; sleep 4
if [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 4 http://127.0.0.1:18081/)" = 200 ]; then
    is "closed" 000 "$(out 18081)"; ufw allow 18081/tcp >/dev/null; is "open by the PUBLISHED port" 200 "$(out 18081)"; ufw delete allow 18081/tcp >/dev/null
    is "status lists it" info "$(key podman-rootless)"
else skip "rootless container did not answer: $(tail -1 /tmp/o | cut -c1-160)"; fi

if [ "$MODE" = both ]; then
    say "an operator's own before.init, without the Podman part"
    cp -a /etc/ufw/before.init /root/hook.ours
    printf '%s\n' '#!/bin/sh' 'for i in iptables ip6tables; do $i -F DOCKER-USER; $i -A DOCKER-USER -j RETURN; done 2>/dev/null' 'exit 0' > /etc/ufw/before.init
    $T install "${FORCE[@]}" >/tmp/o 2>&1; r=$?; is "install still succeeds" 0 $r; [ $r = 0 ] || tail -40 /tmp/o
    is "Docker wired, Podman not" "1 0" "$(grep -cx '# BEGIN UFW-CONTAINERS' /etc/ufw/after.rules) $(grep -cx '# BEGIN UFW-CONTAINERS-PODMAN' /etc/ufw/after.rules)"
    ufw reload >/dev/null; ufw reload >/dev/null; healthy "two reloads with their hook"
    cp -a /root/hook.ours /etc/ufw/before.init
fi

say "rescue, and back"
$T rescue >/tmp/o 2>&1; healthy "rescued"; is "the blocks are out" 0 "$(grep -c UFW-CONTAINERS /etc/ufw/after.rules)"
$T install --podman-plain-rules "${FORCE[@]}" >/tmp/o 2>&1; $T status >/tmp/o 2>&1; is "installed again, green" 0 $?
podman rm -f c4 c6 cp >/dev/null 2>&1; podman pod rm -f p1 >/dev/null 2>&1
exit $rc
