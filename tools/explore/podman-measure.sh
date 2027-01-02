#!/usr/bin/env bash
# MEASUREMENT, not a test: how do Podman's published ports meet ufw?
# Changes the firewall of whatever it runs on. Disposable CI machines only.
set -uo pipefail
[ -n "${CI:-}" ] || { echo "CI only" >&2; exit 1; }
IMG=docker.io/library/busybox:stable
h() { printf '\n## %s\n\n' "$*"; }
code() { printf '```\n'; "$@" 2>&1; printf '```\n'; }
up() {
    ip netns add pr; ip link add pr-h type veth peer name pr-n; ip link set pr-n netns pr
    ip addr add 10.97.0.1/24 dev pr-h; ip link set pr-h up
    ip -n pr addr add 10.97.0.2/24 dev pr-n; ip -n pr link set pr-n up; ip -n pr link set lo up
    ip -n pr route add default via 10.97.0.1
}
probe() { local c; c="$(ip netns exec pr curl -s -o /dev/null -w '%{http_code}' --max-time 4 "http://10.97.0.1:$1/")"; echo "${c:-000}"; }
row() { printf '| %s | %s |\n' "$1" "$2"; }
serve() { podman run -d --name "$1" -p "$2:80" $IMG sh -c 'echo hi >/tmp/index.html; httpd -f -p 80 -h /tmp' >/dev/null || echo "RUN FAILED $1"; sleep 3; }
rules() { iptables-save 2>/dev/null | sed 's/\[[0-9]*:[0-9]*\]/[0:0]/' | grep -v '^#'; }

h "Versions"
code sh -c '. /etc/os-release; echo "$PRETTY_NAME kernel $(uname -r)"; podman --version; iptables --version; ufw version | head -1; docker --version 2>/dev/null; podman info --format "backend={{.Host.NetworkBackend}} {{.Host.NetworkBackendInfo.Version}} dns={{.Host.NetworkBackendInfo.DNS.Version}}"; grep -rhs firewall_driver /etc/containers /usr/share/containers'
up; ufw --force reset >/dev/null; ufw default deny incoming >/dev/null; ufw allow 22/tcp >/dev/null; ufw --force enable
rules > /tmp/r0; nft list ruleset > /tmp/n0 2>/dev/null

h "Rootful: what starting a container adds"
serve c1 18080
rules > /tmp/r1; nft list ruleset > /tmp/n1 2>/dev/null
echo "iptables-save:"; code diff /tmp/r0 /tmp/r1
echo "native nft tables:"; code sh -c 'nft list tables; for t in "inet netavark"; do nft list table $t; done'
echo "FORWARD:"; code iptables -S FORWARD

h "Rootful: who decides"
echo "| state | probe of 18080 (-> container 80) |"; echo "|---|---|"
row "listener check from the host" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 4 http://127.0.0.1:18080/)"
row "ufw default deny, no rule" "$(probe 18080)"
for r in "deny 18080/tcp" "deny 80/tcp" "route deny proto tcp to any port 80"; do
    ufw $r >/dev/null; row "ufw $r" "$(probe 18080)"; ufw --force delete $r >/dev/null 2>&1 || ufw $(echo "$r" | sed 's/^route /route delete /') >/dev/null
done
ufw reload >/dev/null; row "after ufw reload" "$(probe 18080)"
rules > /tmp/r2; echo; echo "what ufw reload changed:"; code diff /tmp/r1 /tmp/r2
podman network reload --all >/dev/null 2>&1; echo "| after podman network reload | $(probe 18080) |"

h "Does a rule at the top of FORWARD stay on top"
iptables -N EXPLORE; iptables -I FORWARD 1 -j EXPLORE
serve c2 18082
echo "after starting another container:"; code iptables -S FORWARD
iptables -A EXPLORE -d 10.88.0.0/16 -i pr-h -j DROP
echo "| a DROP there, probe 18080 / 18082 | $(probe 18080) / $(probe 18082) |"
iptables -F EXPLORE; podman network reload --all >/dev/null 2>&1; echo; echo "after podman network reload:"; code iptables -S FORWARD
iptables -D FORWARD -j EXPLORE; iptables -X EXPLORE
podman rm -f c1 c2 >/dev/null; echo "left after the containers are gone:"; rules > /tmp/r3; code diff /tmp/r0 /tmp/r3

if command -v docker >/dev/null && docker info >/dev/null 2>&1; then
    h "Docker and rootful Podman together"
    docker run -d --name d1 -p 18090:80 $IMG sh -c 'echo hi >/tmp/index.html; httpd -f -p 80 -h /tmp' >/dev/null
    serve c3 18080
    code iptables -S FORWARD; code iptables -S DOCKER-USER
    iptables -I DOCKER-USER -d 10.88.0.0/16 -i pr-h -j DROP
    echo "| DROP for Podman's subnet in DOCKER-USER: podman / docker | $(probe 18080) / $(probe 18090) |"
    iptables -D DOCKER-USER -d 10.88.0.0/16 -i pr-h -j DROP
    echo "| no DROP: podman / docker | $(probe 18080) / $(probe 18090) |"
    docker rm -f d1 >/dev/null; podman rm -f c3 >/dev/null
fi

h "Rootless"
useradd -m -u 4321 rl 2>/dev/null; grep -q '^rl:' /etc/subuid || { echo rl:500000:65536 >> /etc/subuid; echo rl:500000:65536 >> /etc/subgid; }
mkdir -p /run/user/4321; chown rl /run/user/4321; rules > /tmp/r4
as() { sudo -u rl env -C /home/rl HOME=/home/rl XDG_RUNTIME_DIR=/run/user/4321 "$@"; }
as podman --cgroup-manager=cgroupfs run -d --name r1 -p 18081:80 $IMG sh -c 'echo hi >/tmp/index.html; httpd -f -p 80 -h /tmp' 2>&1 | tail -2 | sed 's/^/    /'
sleep 3; rules > /tmp/r5
echo "iptables added:"; code diff /tmp/r4 /tmp/r5
echo "listener:"; code sh -c "ss -Hltnp | grep 18081"
echo "| state | probe of 18081 |"; echo "|---|---|"
row "listener check from the host" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 4 http://127.0.0.1:18081/)"
row "ufw default deny" "$(probe 18081)"
ufw allow 80/tcp >/dev/null; row "ufw allow 80 (container port)" "$(probe 18081)"; ufw --force delete allow 80/tcp >/dev/null
ufw allow 18081/tcp >/dev/null; row "ufw allow 18081 (published port)" "$(probe 18081)"
exit 0
