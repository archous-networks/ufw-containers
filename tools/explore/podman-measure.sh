#!/usr/bin/env bash
# MEASUREMENT round 4, not a test: does the proposed wiring hold, in both boot
# orders, beside the REAL tool and its before.init hook?
# Changes the firewall of whatever it runs on. Disposable CI machines only.
set -uo pipefail
[ -n "${CI:-}" ] || { echo "CI only" >&2; exit 1; }
unset XDG_CONFIG_HOME XDG_DATA_HOME
IMG=docker.io/library/busybox:stable; H=10.97.0.1; P=10.88.0.0/16; D=
WEB='echo hi >/tmp/index.html; exec httpd -f -p 80 -h /tmp'
SYS=no; [ -e /run/systemd/system ] && SYS=yes
CG=(); [ $SYS = yes ] || CG=(--cgroups=disabled)
h() { printf '\n## %s\n\n' "$*"; }
code() { printf '```\n'; "$@" 2>&1; printf '```\n'; }
tbl() { echo "| state | $1 |"; echo "|---|---|"; }
row() { printf '| %s | %s |\n' "$1" "$2"; }
probe() { local c; c="$(ip netns exec pr curl -gs -o /dev/null -w '%{http_code}' --max-time 3 "http://${2:-$H}:$1/")"; echo "${c:-000}"; }
get() { "$1" exec "$2" wget -q -O /dev/null -T 3 "$3" 2>/dev/null && echo yes || echo NO; }
pod() { podman rm -f c1 >/dev/null 2>&1; podman run -d "${CG[@]}" --name c1 -p 18080:80 $IMG sh -c "$WEB" >/dev/null 2>/tmp/e || { echo "PODMAN FAILED"; tail -2 /tmp/e; }; sleep 2; }
dstop() { if [ $SYS = yes ]; then systemctl stop docker.socket docker; else
    for x in dockerd containerd; do pkill -x $x; for _ in $(seq 20); do pgrep -x $x >/dev/null || break; sleep 1; done; done
    rm -f /var/run/docker.pid /var/run/docker.sock /var/run/docker/containerd/containerd.pid; fi >/dev/null 2>&1; sleep 1; }
dstart() { if [ $SYS = yes ]; then systemctl start docker; else dockerd >/tmp/dockerd.log 2>&1 & fi; for _ in $(seq 30); do docker info >/dev/null 2>&1 && break; sleep 1; done
    docker info >/dev/null 2>&1 || { echo "DOCKERD DOWN"; tail -3 /tmp/dockerd.log; }
    D="$(docker network inspect bridge --format "{{range .IPAM.Config}}{{.Subnet}}{{end}}")"
    docker rm -f d1 >/dev/null 2>&1; docker run -d --name d1 -p 18090:80 $IMG sh -c "$WEB" >/dev/null 2>/tmp/e || { echo "DOCKER FAILED"; tail -2 /tmp/e; }; sleep 2; }
order() { iptables -S FORWARD 2>/dev/null | awk '/^-A/{print $NF}' | grep -v '^ufw-[bart]' | paste -sd' '; }

ip netns add pr; ip link add pr-h type veth peer name pr-n; ip link set pr-n netns pr
ip addr add $H/24 dev pr-h; ip addr add fd00:97::1/64 dev pr-h nodad; ip link set pr-h up
ip -n pr addr add 10.97.0.2/24 dev pr-n; ip -n pr addr add fd00:97::2/64 dev pr-n nodad
ip -n pr link set pr-n up; ip -n pr link set lo up; ip -n pr route add default via $H; ip -n pr -6 route add default via fd00:97::1
ip netns exec pr python3 -m http.server 8000 >/dev/null 2>&1 &
h "Versions"
code sh -c '. /etc/os-release; echo "$PRETTY_NAME"; podman --version; docker --version; dpkg -l | awk "/netavark|containernetworking-plugins/{print \$2,\$3}"'
ufw --force reset >/dev/null; ufw default deny incoming >/dev/null; ufw allow 22/tcp >/dev/null; ufw --force enable >/dev/null

command -v docker >/dev/null || exit 0
case "$(podman --version)" in *" 3."*) ECH=CNI-FORWARD ECM="CNI firewall plugin rules" ;; *) ECH=NETAVARK_FORWARD ECM="netavark firewall plugin rules" ;; esac
cp -a /etc/ufw /tmp/ufw.clean
wipe() { # as close to a fresh boot as this gets: no engine, no rule of theirs
    podman rm -f c1 >/dev/null 2>&1; docker rm -f d1 >/dev/null 2>&1; dstop
    ufw --force disable >/dev/null; for t in filter nat raw mangle; do iptables -t $t -F; iptables -t $t -X; done 2>/dev/null
    nft delete table inet netavark 2>/dev/null; ip link del podman0 2>/dev/null; ip link del cni-podman0 2>/dev/null; rm -rf /run/netavark /run/containers/networks 2>/dev/null; }
wire() { # the real tool for Docker, then the proposal for Podman as its own block
    dstart; /w/ufw-containers install --unsupported --force --no-selfheal >/tmp/inst 2>&1 || ./ufw-containers install --unsupported --force --no-selfheal >/tmp/inst 2>&1
    grep -q "^# BEGIN UFW-CONTAINERS" /etc/ufw/after.rules || { echo "TOOL DID NOT INSTALL"; tail -5 /tmp/inst; }
    cat >> /etc/ufw/after.rules <<R
# BEGIN PODMAN-PROTOTYPE
*filter
:ufw-user-input - [0:0]
:ufw-user-forward - [0:0]
:ufw-podman-check - [0:0]
-A ufw-podman-check -j ufw-user-forward
-A ufw-podman-check -j ufw-user-input
-A ufw-podman-check -j DROP
-I DOCKER-USER 1 -d $P -j ufw-podman-check
-I DOCKER-USER 1 -s $P -d $P -j RETURN
-I DOCKER-USER 1 -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
COMMIT
# END PODMAN-PROTOTYPE
R
    { echo '#!/bin/sh'; echo "iptables -F ufw-podman-check 2>/dev/null || true"
      echo "iptables -N $ECH 2>/dev/null || true"
      echo "iptables -C FORWARD -m comment --comment '$ECM' -j $ECH 2>/dev/null || iptables -A FORWARD -m comment --comment '$ECM' -j $ECH"
      tail -n +2 /etc/ufw/before.init; } > /tmp/bi; cat /tmp/bi > /etc/ufw/before.init; chmod 0750 /etc/ufw/before.init; }
healthy() { row "$1: ufw active / logging chains / SSH rule" "$(ufw status | grep -c 'Status: active') / $(iptables -S 2>/dev/null | grep -cE '^-N ufw.*logging') / $(iptables -S ufw-user-input 2>/dev/null | grep -c 'dport 22 ')"; }
show() { row "$1: FORWARD" "$(order)"; row "$1: podman->docker / docker->podman" "$(get podman c1 http://$H:18090/) / $(get docker d1 http://$H:18080/)"; row "$1: outside -> docker / podman" "$(probe 18090) / $(probe 18080)"; }
for w in unwired wired; do
    wipe; rm -rf /etc/ufw; cp -a /tmp/ufw.clean /etc/ufw; ufw --force enable >/dev/null
    [ $w = wired ] && wire
    for first in podman docker; do
        h "Boot order: $first first, $w"
        wipe; ufw --force enable >/dev/null; tbl "result"
        if [ $first = podman ]; then pod; dstart; else dstart; pod; fi
        row "subnets used: podman / docker, and podman's real route" "$P / $D / $(ip -4 route show | awk '/podman/{print $1}' | paste -sd' ')"
        show "after boot"
        [ $w = wired ] || continue
        healthy "after boot"
        pod; show "podman container recreated"
        dstop; dstart; show "docker restarted"
        ufw reload >/tmp/e 2>&1; ufw reload >/tmp/e 2>&1; healthy "ufw reload twice ($(tail -1 /tmp/e))"; show "ufw reload twice"
        podman network reload --all >/dev/null 2>&1; show "podman network reload"
        ufw allow 80/tcp >/dev/null; show "ufw allow 80"; ufw delete allow 80/tcp >/dev/null
        ufw route allow proto tcp from $P to $D port 80 >/dev/null; show "route allow podman->docker only"; ufw route delete allow proto tcp from $P to $D port 80 >/dev/null
        ufw route allow proto tcp from $D to $P port 80 >/dev/null; show "route allow docker->podman only"; ufw route delete allow proto tcp from $D to $P port 80 >/dev/null
        show "all rules removed"; healthy "end"
        row "podman -> outside / docker -> outside" "$(get podman c1 http://10.97.0.2:8000/) / $(get docker d1 http://10.97.0.2:8000/)"
    done
done
h "The wiring"; code sh -c "iptables -S FORWARD; iptables -S DOCKER-USER; iptables -S ufw-podman-check; iptables -S $ECH"
exit 0
