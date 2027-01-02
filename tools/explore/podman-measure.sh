#!/usr/bin/env bash
# MEASUREMENT round 2, not a test: what opens a Podman port under ufw, and do
# Docker and Podman containers reach each other? Changes the firewall of
# whatever it runs on. Disposable CI machines only.
set -uo pipefail
[ -n "${CI:-}" ] || { echo "CI only" >&2; exit 1; }
unset XDG_CONFIG_HOME XDG_DATA_HOME
IMG=docker.io/library/busybox:stable; H=10.97.0.1
WEB='echo hi >/tmp/index.html; exec httpd -f -p 80 -h /tmp'
CG=(); [ -e /run/systemd/system ] || CG=(--cgroups=disabled)
h() { printf '\n## %s\n\n' "$*"; }
code() { printf '```\n'; "$@" 2>&1; printf '```\n'; }
tbl() { echo "| state | $1 |"; echo "|---|---|"; }
row() { printf '| %s | %s |\n' "$1" "$2"; }
probe() { local c; c="$(ip netns exec pr curl -s -o /dev/null -w '%{http_code}' --max-time 3 "http://$H:$1/")"; echo "${c:-000}"; }
pin() { podman exec "$1" wget -q -O /dev/null -T 3 "$2" 2>/dev/null && echo yes || echo NO; }
din() { docker exec "$1" wget -q -O /dev/null -T 3 "$2" 2>/dev/null && echo yes || echo NO; }
serve() { podman run -d "${CG[@]}" --name "$1" -p "$2:80" $IMG sh -c "$WEB" 2>&1 | tail -1 | cut -c1-90 | sed 's/^/    /'; sleep 3; }
with() { # label, port, ufw rule words
    local l=$1 p=$2; shift 2; ufw "$@" >/dev/null; row "$l" "$(probe "$p")"
    if [ "$1" = route ]; then shift; ufw route delete "$@" >/dev/null; else ufw delete "$@" >/dev/null; fi; }

ip netns add pr; ip link add pr-h type veth peer name pr-n; ip link set pr-n netns pr
ip addr add $H/24 dev pr-h; ip link set pr-h up; ip -n pr addr add 10.97.0.2/24 dev pr-n
ip -n pr link set pr-n up; ip -n pr link set lo up; ip -n pr route add default via $H
h "Versions"
code sh -c '. /etc/os-release; echo "$PRETTY_NAME"; podman --version; iptables --version; docker --version 2>/dev/null; dpkg -l | awk "/netavark|containernetworking/{print \$2,\$3}"'
ufw --force reset >/dev/null; ufw default deny incoming >/dev/null; ufw allow 22/tcp >/dev/null

h "Rootful: what opens a published port (18080 -> 80)"
ufw --force disable >/dev/null; serve c1 18080
tbl "outside reaches 18080"
row "ufw DISABLED (control)" "$(probe 18080)"
ufw --force enable >/dev/null
row "ufw on, no rule" "$(probe 18080)"
with "allow 18080 (published)" 18080 allow 18080/tcp
with "allow 80 (container port)" 18080 allow 80/tcp
with "route allow port 18080" 18080 route allow proto tcp to any port 18080
with "route allow port 80" 18080 route allow proto tcp to any port 80
with "route allow to 10.88.0.0/16 port 80" 18080 route allow proto tcp to 10.88.0.0/16 port 80
row "rules removed again" "$(probe 18080)"
ufw default allow routed >/dev/null; row "ufw default ALLOW routed" "$(probe 18080)"; ufw default deny routed >/dev/null
row "default deny routed again" "$(probe 18080)"
echo; tbl "container reaches the internet"
row "ufw on, default deny routed" "$(pin c1 http://1.1.1.1/)"
ufw --force disable >/dev/null; row "ufw disabled (control)" "$(pin c1 http://1.1.1.1/)"; ufw --force enable >/dev/null
code iptables -S FORWARD; code sh -c 'nft list table inet netavark 2>/dev/null | grep -vE "^$" | head -60'

if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
    h "Docker and rootful Podman, each to the other's published port"
    docker run -d --name d1 -p 18090:80 $IMG sh -c "$WEB" >/dev/null 2>&1; sleep 2
    sudo install -m 0755 ./ufw-containers /usr/local/sbin/ufw-containers
    { ufw-containers install || ufw-containers install --unsupported --force; } >/tmp/inst 2>&1; echo "install rc=$?"
    both() { row "$1: podman -> docker" "$(pin c1 http://$H:18090/)"; row "$1: docker -> podman" "$(din d1 http://$H:18080/)"; row "$1: outside -> docker / podman" "$(probe 18090) / $(probe 18080)"; }
    order() { iptables -S FORWARD | awk '/^-A/{print $NF}' | head -4 | paste -sd' '; }
    tbl "reached"
    row "order of FORWARD" "$(order)"; both "no rule"
    systemctl restart docker; sleep 12; docker start d1 >/dev/null; sleep 2
    row "order after a Docker restart" "$(order)"; both "docker restarted"
    podman rm -f -t 0 c1 >/dev/null; serve c1 18080 >/dev/null
    row "order after a new Podman container" "$(order)"; both "podman container recreated"
    ufw reload >/dev/null; row "order after ufw reload" "$(order)"; both "ufw reloaded"
    ufw allow 80/tcp >/dev/null; both "ufw allow 80"; ufw delete allow 80/tcp >/dev/null
    ufw route allow proto tcp from 10.88.0.0/16 to 172.17.0.0/16 port 80 >/dev/null
    ufw route allow proto tcp from 172.17.0.0/16 to 10.88.0.0/16 port 80 >/dev/null; both "route allow both ways"
    docker rm -f d1 >/dev/null
fi
podman rm -f -t 0 c1 >/dev/null 2>&1

h "Rootless (18081 -> 80)"
ufw --force reset >/dev/null; ufw allow 22/tcp >/dev/null; ufw --force enable >/dev/null
useradd -m -u 4321 rl 2>/dev/null; grep -q '^rl:' /etc/subuid || { echo rl:500000:65536 >> /etc/subuid; echo rl:500000:65536 >> /etc/subgid; }
mkdir -p /run/user/4321; chown rl /run/user/4321
cd /home/rl && sudo -u rl env -i PATH="$PATH" HOME=/home/rl XDG_RUNTIME_DIR=/run/user/4321 podman --cgroup-manager=cgroupfs run -d --name r1 -p 18081:80 $IMG sh -c "$WEB" 2>&1 | tail -2 | cut -c1-200 | sed 's/^/    /'
sleep 4; code sh -c "ss -Hltnp | grep 18081"
tbl "outside reaches 18081"
row "from the host itself (control)" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 4 http://127.0.0.1:18081/)"
row "no rule" "$(probe 18081)"
with "allow 80 (container port)" 18081 allow 80/tcp
with "allow 18081 (published)" 18081 allow 18081/tcp
exit 0
