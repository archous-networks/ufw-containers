#!/usr/bin/env bash
#
# Podman on one distribution and one iptables backend: once beside Docker, once
# with no Docker at all.
#
#   tests/podman-leg.sh <base-image> <nft|legacy> [both|alone]
#
# The same kind of container as container-leg.sh (systemd as pid 1, its own
# network namespace, so nothing here reaches this machine's firewall). The
# checks are in podman-checks.sh, which runs INSIDE it, before and after an
# init boot. CI only: see CLAUDE.md about the maintenance host.
set -uo pipefail
BASE="${1:?usage: podman-leg.sh <base-image> <nft|legacy> [both|alone]}"
BACKEND="${2:?usage: podman-leg.sh <base-image> <nft|legacy> [both|alone]}"
MODES="${3:-both alone}"
[ -n "${CI:-}" ] || { echo "CI only" >&2; exit 1; }
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(dirname "$HERE")"
IMG=python:3-alpine
say() { printf '\n== %s\n' "$*"; }
SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO=sudo
# A container cannot load modules; see container-leg.sh.
for m in ip_tables iptable_filter iptable_nat iptable_mangle ip6_tables ip6table_filter ip6table_nat nf_tables overlay br_netfilter tun fuse; do
    $SUDO modprobe "$m" 2>/dev/null || true
done

say "build"
docker build -q --build-arg "BASE=$BASE" -t podman-leg-base "$HERE/containers" || exit 1
for mode in $MODES; do
    drop=""; [ "$mode" = alone ] && drop="apt-get purge -y -qq 'docker*' 'containerd*' && rm -rf /var/lib/docker && ! command -v docker &&"
    docker build -q -t "podman-leg-$mode" - <<D || exit 1
FROM podman-leg-base
RUN apt-get update -qq && $drop apt-get install -y -qq podman uidmap slirp4netns fuse-overlayfs python3 crun && { apt-get install -y -qq passt || true; } && { apt-get install -y -qq catatonit || true; }
D
done
docker pull -q "$IMG" >/dev/null || exit 1

run_mode() {   # $1 = mode; its own container, network namespace and daemons
    local mode="$1" rc=0 flush N="podman-leg-$1"
    dexec() { docker exec "$N" "$@"; }
    booted() {
        for _ in $(seq 60); do
            case "$(dexec systemctl is-system-running 2>/dev/null)" in running|degraded) return 0 ;; esac; sleep 1
        done; return 1
    }
    say "$BASE / $BACKEND / $mode"
    docker rm -fv "$N" >/dev/null 2>&1
    docker run -d --name "$N" --privileged --cgroupns=host -v /sys/fs/cgroup:/sys/fs/cgroup:rw \
        -v /var/lib/docker -v /var/lib/containerd -v /var/lib/containers -v /home \
        --tmpfs /run --tmpfs /run/lock --tmpfs /tmp:exec,mode=1777 "podman-leg-$mode" >/dev/null || return 1
    booted || echo "note: systemd did not settle"
    if [ "$BACKEND" = legacy ]; then flush='nft flush ruleset;'; else flush=''; fi
    dexec sh -c "update-alternatives --set iptables /usr/sbin/iptables-$BACKEND && update-alternatives --set ip6tables /usr/sbin/ip6tables-$BACKEND && $flush
        if [ $mode = both ]; then systemctl restart docker; fi" >/dev/null || return 1
    dexec mkdir -p /root/w
    tar -C "$REPO" -cf - ufw-containers tests | docker exec -i "$N" tar -C /root/w -xf - || return 1
    docker save "$IMG" | docker exec -i "$N" sh -c 'cat > /opt/img.tar' || return 1
    dexec /root/w/tests/podman-checks.sh "$mode" main || rc=1
    say "$mode: init boot"
    docker restart "$N" >/dev/null; booted || echo "note: systemd did not settle"
    sleep 25      # the self-heal unit waits 20s before it looks
    dexec /root/w/tests/podman-checks.sh "$mode" afterboot || rc=1
    docker rm -fv "$N" >/dev/null 2>&1
    return $rc
}

# The modes share nothing, so they run side by side. Each writes its own log,
# printed whole afterwards: two interleaved logs would be unreadable.
LOGS="$(mktemp -d)"; rc=0; pids=()
for mode in $MODES; do run_mode "$mode" > "$LOGS/$mode" 2>&1 & pids+=($!); done
for pid in "${pids[@]}"; do wait "$pid" || rc=1; done
for mode in $MODES; do cat "$LOGS/$mode"; done
rm -rf "$LOGS"
say "podman leg $BASE / $BACKEND -> rc=$rc"
exit $rc
