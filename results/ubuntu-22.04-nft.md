
== build
sha256:bb7cc6754c4568f03f75b47e0f1c0d31d670adce73c18543b283d8f88002f539
sha256:05cba24a4d13e1caed49b2a88ab18618a547733de1a7c31f10c9920b7db8702d
sha256:86f516aa1cd2b2faabadf0c1d305ef6685213430a66f24aa565f9c279a3b49a2

== ubuntu:22.04 / nft / both

-- setup (both): Ubuntu 22.04.5 LTS, podman version 3.4.4, iptables v1.8.7 (nf_tables)
pass  control: ufw off, the port answers
pass  before: ufw's default closes it
pass  before: neither is asked for a rule: podman->docker docker->podman

-- install asks before plain rules apply
pass  --dry-run writes nothing
pass  it lists the port and the rule
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  installed: ufw active, chains complete, SSH rule live
pass  plain allow does not open Podman yet
pass  ...and does open Docker
pass  a route rule opens it
pass  confirmed: plain allow opens it
pass  the confirmation is remembered
pass  rule gone, closed again
pass  the PUBLISHED port is not the one to name

ufw-containers status
  [32menvironment is a supported one[0m
  [32mufw active[0m
  [32mufw chains complete (12 logging chains)[0m
  [32mSSH rule present (port 22 (a guess: no sshd found))[0m
  version 2.1.0 (stanza matches)
  [32mbefore.init hook installed[0m
  [32mself-heal unit enabled, and /usr/local/sbin/ufw-containers is executable[0m
  [32mblocked container traffic is logged (UFW CONTAINER BLOCK)[0m
  [32m`ufw route` rules are honoured (1 jumps into ufw-user-forward)[0m
  [32mIPv4 wired (1 jumps into ufw-user-input)[0m
  [32mDOCKER-USER is reached from FORWARD[0m
  [32mall Docker IPv4 subnets are covered[0m
  containers: 1 running, 0 with a static address  ('ufw-containers containers' to list)
  [32mPodman wired[0m
  [32mplain ufw rules apply to Podman, by CONTAINER port[0m
  [32mDocker and Podman containers reach each other only by ufw rule[0m
  [32mall Podman subnets are covered[0m
  IPv6: Docker has no v6 networks; nothing to wire
  published ports also listen on IPv6 — closed unless a ufw rule allows the PUBLISHED port:
            18090/tcp   (container port 80)
            These are listeners on the host (docker-proxy), so the stanza never sees
            their IPv6 traffic. Plain 'ufw allow|deny <port>' governs it, by the
            PUBLISHED port. A rule for a different container port covers IPv4 only.
pass  status is green

-- each engine is an outsider to the other
pass  no rule: podman->docker docker->podman
pass  route podman->docker: podman->docker docker->podman
pass  route docker->podman: podman->docker docker->podman

-- it survives
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  two reloads: ufw active, chains complete, SSH rule live
pass  container recreated: podman->docker docker->podman
pass  podman network reload: podman->docker docker->podman
pass  docker restarted: podman->docker docker->podman
pass  docker starts with Podman already running
pass  podman first: podman->docker docker->podman
pass  closed
pass  open with a rule
pass  allow 80: podman->docker docker->podman

-- self-heal and status notice damage
pass  emptied chain: status
pass  ...repaired
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  Podman's jump on top: status
pass  ...repaired
pass  after the repair: podman->docker docker->podman
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  after repairs: ufw active, chains complete, SSH rule live

-- a new network, IPv4 and IPv6
time="2027-01-02T06:10:31Z" level=warning msg="Error validating CNI config file /etc/cni/net.d/six.conflist: [plugin firewall does not support config version \"1.0.0\"]"
pass  status reports the uncovered networks
pass  install covers them
pass  closed, v4 and v6
pass  open with a rule, v4 and v6

-- a pod
pass  closed
pass  open with a rule
pass  its port is listed

-- outbound
pass  a Podman container reaches the outside
pass  status does not claim otherwise

-- rootless
pass  closed
pass  open by the PUBLISHED port
pass  status lists it

-- an operator's own before.init, without the Podman part
pass  install still succeeds
pass  Docker wired, Podman not
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  two reloads with their hook: ufw active, chains complete, SSH rule live

-- rescue, and back
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  rescued: ufw active, chains complete, SSH rule live
pass  the blocks are out
pass  installed again, green

== both: init boot

-- after an init boot
Jan 02 06:10:18 9ffae46be3b9 ufw-containers-selfheal[16930]: Podman's rules are missing or out of order - reloading ufw
Jan 02 06:10:22 9ffae46be3b9 ufw-containers-selfheal[19467]: Podman's rules are missing or out of order - reloading ufw
Jan 02 06:12:28 9ffae46be3b9 ufw-containers-selfheal[997]: ufw healthy at boot
pass  booted: ufw active, chains complete, SSH rule live
pass  status is green
pass  closed without a rule
pass  no rule: podman->docker docker->podman
pass  plain allow, as confirmed before the boot
pass  allow 80: podman->docker docker->podman

-- remove
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  removed: ufw active, chains complete, SSH rule live
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  no trace left
pass  plain allow no longer applies
pass  ufw's own route rule still does (control)

== ubuntu:22.04 / nft / alone

-- setup (alone): Ubuntu 22.04.5 LTS, podman version 3.4.4, iptables v1.8.7 (nf_tables)
pass  control: ufw off, the port answers
pass  before: ufw's default closes it

-- install asks before plain rules apply
pass  --dry-run writes nothing
pass  it lists the port and the rule
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  installed: ufw active, chains complete, SSH rule live
pass  plain allow does not open Podman yet
pass  a route rule opens it
pass  confirmed: plain allow opens it
pass  the confirmation is remembered
pass  rule gone, closed again
pass  the PUBLISHED port is not the one to name

ufw-containers status
  [32menvironment is a supported one[0m
  [32mufw active[0m
  [32mufw chains complete (11 logging chains)[0m
  [32mSSH rule present (port 22 (a guess: no sshd found))[0m
  version 2.1.0 (stanza matches)
  [32mbefore.init hook installed[0m
  [32mself-heal unit enabled, and /usr/local/sbin/ufw-containers is executable[0m
  [32mblocked container traffic is logged (UFW CONTAINER BLOCK)[0m
  [32mPodman wired[0m
  [32mplain ufw rules apply to Podman, by CONTAINER port[0m
  [32mall Podman subnets are covered[0m
pass  status is green

-- each engine is an outsider to the other

-- it survives
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  two reloads: ufw active, chains complete, SSH rule live
pass  closed
pass  open with a rule

-- self-heal and status notice damage
pass  emptied chain: status
pass  ...repaired
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  after repairs: ufw active, chains complete, SSH rule live

-- a new network, IPv4 and IPv6
time="2027-01-02T06:08:53Z" level=warning msg="Error validating CNI config file /etc/cni/net.d/six.conflist: [plugin firewall does not support config version \"1.0.0\"]"
pass  status reports the uncovered networks
pass  install covers them
pass  closed, v4 and v6
pass  open with a rule, v4 and v6

-- a pod
pass  closed
pass  open with a rule
pass  its port is listed

-- outbound
pass  a Podman container reaches the outside
pass  status does not claim otherwise

-- rootless
pass  closed
pass  open by the PUBLISHED port
pass  status lists it

-- rescue, and back
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  rescued: ufw active, chains complete, SSH rule live
pass  the blocks are out
pass  installed again, green

== alone: init boot

-- after an init boot
Jan 02 06:08:51 2dc3f25ee63d ufw-containers-selfheal[10376]: Podman's rules are missing or out of order - reloading ufw
Jan 02 06:10:39 2dc3f25ee63d ufw-containers-selfheal[647]: ufw healthy at boot (Podman only)
pass  booted: ufw active, chains complete, SSH rule live
pass  status is green
pass  closed without a rule
pass  plain allow, as confirmed before the boot

-- remove
# Warning: iptables-legacy tables present, use iptables-legacy to see them
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  removed: ufw active, chains complete, SSH rule live
# Warning: iptables-legacy tables present, use iptables-legacy to see them
pass  no trace left
pass  plain allow no longer applies
pass  ufw's own route rule still does (control)

== podman leg ubuntu:22.04 / nft -> rc=0
