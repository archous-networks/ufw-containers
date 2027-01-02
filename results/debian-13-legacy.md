
== build
sha256:6def382f687f19ddf7a69b1b627bed0beefaa5495f43e26179b171cd8731047d
sha256:353244a66cca98e8af503f086a4d4949dd84866a1498d6d35c65946a41310dec
sha256:efbddd0abf591e0f7ac21ff0b811994a5fa2319588252a1d9445f3230834a7ce

== debian:13 / legacy / both

-- setup (both): Debian GNU/Linux 13 (trixie), podman version 5.4.2, iptables v1.8.11 (legacy)
pass  control: ufw off, the port answers
pass  before: ufw's default closes it
pass  before: neither is asked for a rule: podman->docker docker->podman

-- install asks before plain rules apply
pass  --dry-run writes nothing
pass  it lists the port and the rule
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
  [33mufw blocks Podman containers from reaching the outside (this Podman uses nftables):[0m
            sudo ufw route allow in on podman0 out on eth0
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
pass  Podman's jump on top: status
pass  ...repaired
pass  after the repair: podman->docker docker->podman
pass  after repairs: ufw active, chains complete, SSH rule live

-- a new network, IPv4 and IPv6
pass  status reports the uncovered networks
pass  install covers them
pass  closed, v4 and v6
pass  open with a rule, v4 and v6

-- a pod
pass  closed
pass  open with a rule
pass  its port is listed

-- outbound
pass  blocked by ufw, and status says so
pass  the rule it prints opens it
pass  and does not open Docker: podman->docker docker->podman

-- rootless
pass  closed
pass  open by the PUBLISHED port
pass  status lists it

-- an operator's own before.init, without the Podman part
pass  install still succeeds
pass  Docker wired, Podman not
pass  two reloads with their hook: ufw active, chains complete, SSH rule live

-- rescue, and back
pass  rescued: ufw active, chains complete, SSH rule live
pass  the blocks are out
pass  installed again, green

== both: init boot

-- after an init boot
Jan 02 06:07:59 dec8203a17c9 ufw-containers-selfheal[12332]: Podman's rules are missing or out of order - reloading ufw
Jan 02 06:08:03 dec8203a17c9 ufw-containers-selfheal[14457]: Podman's rules are missing or out of order - reloading ufw
Jan 02 06:09:44 dec8203a17c9 ufw-containers-selfheal[585]: ufw healthy at boot
pass  booted: ufw active, chains complete, SSH rule live
pass  status is green
pass  closed without a rule
pass  no rule: podman->docker docker->podman
pass  plain allow, as confirmed before the boot
pass  allow 80: podman->docker docker->podman

-- remove
pass  removed: ufw active, chains complete, SSH rule live
pass  no trace left
pass  plain allow no longer applies
pass  ufw's own route rule still does (control)

== debian:13 / legacy / alone

-- setup (alone): Debian GNU/Linux 13 (trixie), podman version 5.4.2, iptables v1.8.11 (legacy)
pass  control: ufw off, the port answers
pass  before: ufw's default closes it

-- install asks before plain rules apply
pass  --dry-run writes nothing
pass  it lists the port and the rule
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
  [33mufw blocks Podman containers from reaching the outside (this Podman uses nftables):[0m
            sudo ufw route allow in on podman0 out on eth0
pass  status is green

-- each engine is an outsider to the other

-- it survives
pass  two reloads: ufw active, chains complete, SSH rule live
pass  closed
pass  open with a rule

-- self-heal and status notice damage
pass  emptied chain: status
pass  ...repaired
pass  after repairs: ufw active, chains complete, SSH rule live

-- a new network, IPv4 and IPv6
pass  status reports the uncovered networks
pass  install covers them
pass  closed, v4 and v6
pass  open with a rule, v4 and v6

-- a pod
pass  closed
pass  open with a rule
pass  its port is listed

-- outbound
pass  blocked by ufw, and status says so
pass  the rule it prints opens it

-- rootless
pass  closed
pass  open by the PUBLISHED port
pass  status lists it

-- rescue, and back
pass  rescued: ufw active, chains complete, SSH rule live
pass  the blocks are out
pass  installed again, green

== alone: init boot

-- after an init boot
Jan 02 06:06:37 5fce05c797a6 ufw-containers-selfheal[7895]: Podman's rules are missing or out of order - reloading ufw
Jan 02 06:07:56 5fce05c797a6 ufw-containers-selfheal[298]: ufw healthy at boot (Podman only)
pass  booted: ufw active, chains complete, SSH rule live
pass  status is green
pass  closed without a rule
pass  plain allow, as confirmed before the boot

-- remove
pass  removed: ufw active, chains complete, SSH rule live
pass  no trace left
pass  plain allow no longer applies
pass  ufw's own route rule still does (control)

== podman leg debian:13 / legacy -> rc=0
