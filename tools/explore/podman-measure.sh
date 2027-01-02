#!/usr/bin/env bash
# MEASUREMENT round 3, not a test: does the proposed wiring hold, in both boot
# orders? Plus IPv6, custom networks, pods and outbound traffic.
# Changes the firewall of whatever it runs on. Disposable CI machines only.
set -uo pipefail
[ -n "${CI:-}" ] || { echo "CI only" >&2; exit 1; }
unset XDG_CONFIG_HOME XDG_DATA_HOME
IMG=docker.io/library/busybox:stable; H=10.97.0.1; P=10.88.0.0/16; D=172.17.0.0/16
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
dstop() { if [ $SYS = yes ]; then systemctl stop docker.socket docker; else pkill -x dockerd; sleep 4; pkill -x containerd; rm -f /var/run/docker.pid; fi >/dev/null 2>&1; sleep 2; }
dstart() { if [ $SYS = yes ]; then systemctl start docker; else dockerd >/tmp/dockerd.log 2>&1 & fi; for _ in $(seq 30); do docker info >/dev/null 2>&1 && break; sleep 1; done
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

h "Outbound, IPv6, custom networks, pods (Podman alone)"
pod; tbl "result"
row "container -> outside, ufw default deny routed" "$(get podman c1 http://10.97.0.2:8000/)"
ufw --force disable >/dev/null; row "container -> outside, ufw disabled (control)" "$(get podman c1 http://10.97.0.2:8000/)"; ufw --force enable >/dev/null
if podman network create --ipv6 --subnet 10.90.0.0/24 --subnet fd00:90::/64 n6 >/tmp/e 2>&1; then
    podman run -d "${CG[@]}" --network n6 --name c6 -p 18086:80 $IMG sh -c "$WEB" >/dev/null 2>/tmp/e || tail -1 /tmp/e; sleep 2
    row "custom network v4 / v6, no rule" "$(probe 18086) / $(probe 18086 '[fd00:97::1]')"
    ufw route allow proto tcp to any port 80 >/dev/null
    row "custom network v4 / v6, route allow 80" "$(probe 18086) / $(probe 18086 '[fd00:97::1]')"
    ufw route delete allow proto tcp to any port 80 >/dev/null
    ufw --force disable >/dev/null; row "custom network v4 / v6, ufw disabled (control)" "$(probe 18086) / $(probe 18086 '[fd00:97::1]')"; ufw --force enable >/dev/null
else row "ipv6 network" "could not create: $(tail -1 /tmp/e)"; fi
podman pod create --name p1 -p 18087:80 >/dev/null 2>/tmp/e && podman run -d "${CG[@]}" --pod p1 --name cp $IMG sh -c "$WEB" >/dev/null 2>/tmp/e || { echo "pod failed"; tail -1 /tmp/e; }; sleep 2
row "pod, no rule" "$(probe 18087)"; ufw route allow proto tcp to any port 80 >/dev/null; row "pod, route allow 80" "$(probe 18087)"; ufw route delete allow proto tcp to any port 80 >/dev/null
podman rm -f cp c6 c1 >/dev/null 2>&1; podman pod rm -f p1 >/dev/null 2>&1; podman network rm n6 >/dev/null 2>&1

command -v docker >/dev/null || exit 0
case "$(podman --version)" in *" 3."*) ECH=CNI-FORWARD ECM="CNI firewall plugin rules" ;; *) ECH=NETAVARK_FORWARD ECM="netavark firewall plugin rules" ;; esac
wipe() { # as close to a fresh boot as this gets: no engine, no rule of theirs
    podman rm -f c1 >/dev/null 2>&1; docker rm -f d1 >/dev/null 2>&1; dstop
    ufw --force disable >/dev/null; for t in filter nat raw mangle; do iptables -t $t -F; iptables -t $t -X; done 2>/dev/null
    nft delete table inet netavark 2>/dev/null; ip link del podman0 2>/dev/null; rm -rf /run/netavark /run/containers/networks 2>/dev/null; ufw --force enable >/dev/null; }
wire() { # the proposal. DOCKER-USER is the one entry; Podman's chain is declared below it in advance
    iptables -N DOCKER-USER; iptables -N PODCHK; iptables -N $ECH; iptables -N DROPIT; iptables -A DROPIT -j DROP
    iptables -A PODCHK -j ufw-user-forward; iptables -A PODCHK -j ufw-user-input; iptables -A PODCHK -j DROPIT
    iptables -A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
    iptables -A DOCKER-USER -s $P -d $P -j RETURN; iptables -A DOCKER-USER -d $P -j PODCHK
    iptables -A DOCKER-USER -s $D -j RETURN
    for c in ufw-user-forward ufw-user-input DROPIT; do iptables -A DOCKER-USER -d $D -j $c; done
    iptables -I FORWARD 1 -m comment --comment "$ECM" -j $ECH; iptables -I FORWARD 1 -j DOCKER-USER; }
show() { row "$1: FORWARD" "$(order)"; row "$1: podman->docker / docker->podman" "$(get podman c1 http://$H:18090/) / $(get docker d1 http://$H:18080/)"; row "$1: outside -> docker / podman" "$(probe 18090) / $(probe 18080)"; }
for first in podman docker; do
    for w in unwired wired; do
        h "Boot order: $first first, $w"
        wipe; [ $w = wired ] && wire; tbl "result"
        if [ $first = podman ]; then pod; dstart; else dstart; pod; fi
        show "after boot"
        [ $w = wired ] || continue
        pod; show "podman container recreated"
        dstop; dstart; show "docker restarted"
        ufw reload >/dev/null; show "ufw reload"
        podman network reload --all >/dev/null 2>&1; show "podman network reload"
        ufw allow 80/tcp >/dev/null; show "ufw allow 80"; ufw delete allow 80/tcp >/dev/null
        ufw route allow proto tcp from $P to $D port 80 >/dev/null; show "route allow podman->docker only"; ufw route delete allow proto tcp from $P to $D port 80 >/dev/null
        row "podman -> outside / docker -> outside" "$(get podman c1 http://10.97.0.2:8000/) / $(get docker d1 http://10.97.0.2:8000/)"
    done
done
exit 0
