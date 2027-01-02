# Podman

Plain `ufw` rules can govern rootful Podman's published ports as they do Docker's, with
Podman alone or with both engines on one host. Since 2.1.0.

```bash
sudo ufw-containers install                        # wires Podman too, if it is here
sudo ufw-containers install --podman-plain-rules   # ...and lets plain `ufw allow` open its ports
```

## What each kind of rule does

| | Docker | rootful Podman | rootless Podman |
|---|---|---|---|
| no rule | closed | closed | ufw's default incoming policy |
| `ufw allow 80/tcp` | opens container port 80 | the same, **once you confirm** | opens **published** port 80 |
| `ufw route allow proto tcp to any port 80` | opens it | opens it | nothing |

Rules name the **container** port for both engines: `-p 8080:80` needs a rule for 80.
Rootless Podman is the exception. Its published ports are ordinary listeners on the host,
so this tool has nothing to do there, and `status` lists them.

## Why plain rules have to be confirmed

Podman starts out the opposite way round from Docker. Its published ports are closed by
ufw's default policy, and a plain `ufw allow` has never affected them. Applying plain rules
therefore **opens** things: an `ufw allow 80/tcp` written for a web server on the host would
also open container port 80 on every Podman container.

So `install` lists the ports your rules would open, leaves plain rules off for Podman, and
prints the command that confirms. The answer is kept in the stanza and survives later
installs. `--no-podman-plain-rules` takes it back. `remove` and `rescue` take out the stanza,
so after either one you confirm again.

## Docker and Podman containers reach each other only by rule

Without this tool, and with no ufw rule at all, a container of either engine reaches the
other's containers. Wired, each engine is an outsider to the other:

```bash
# from Podman's default network to a Docker network, and not back
sudo ufw route allow proto tcp from 10.88.0.0/16 to 172.17.0.0/16 port 5432
```

A plain `ufw allow 5432/tcp` opens it too, to everybody.

## How it is wired

Podman gets its own block, between `# BEGIN UFW-CONTAINERS-PODMAN` and its `END`. Its chain,
`ufw-containers-podman`, lets Podman-to-Podman traffic go, asks `ufw-user-forward`, then
`ufw-user-input` if confirmed, then logs and drops. Two places send traffic there:

- **`ufw-after-forward`**, ufw's own chain. This is all there is without Docker, and it
  covers the time at boot before Docker has started.
- **the top of `DOCKER-USER`**, when Docker is here. It has to come before the line that
  exempts Docker's own subnets, or Docker's containers would skip it.

The order in `FORWARD` matters as well. Podman's own chain accepts everything its containers
send, and Podman puts the jump to it at the very top, above `DOCKER-USER`. But it does that
only if the jump is **missing**. So `before.init` creates it first, lower down, and moves
`DOCKER-USER` back to the top if Podman's jump is already above it. `status` checks the order
and the self-heal unit repairs it.

Podman's chain must **not** be declared in `after.rules`. That would empty it of Podman's own
rules at every `ufw reload`.

## Containers that cannot reach the outside (Debian 13)

Newer Podman writes nftables rules in a table of its own, and an accept there does not
override ufw's default of dropping routed traffic. Containers then have no way out. This
happens without this tool too. `status` notices, and prints the rule that fixes it, in this
form:

```bash
sudo ufw route allow in on podman0 out on eth0
```

It names the outgoing interface, so it does not open the way to Docker's containers.

## Limits

- **Platforms:** Debian 12 and 13, Ubuntu 22.04 and 24.04, each on both iptables backends.
  Elsewhere `install` wires Docker, leaves Podman alone and says so.
- **Bridge networks only.** macvlan and ipvlan containers sit on the LAN directly; `status`
  names them.
- **Re-run `install` after creating a Podman network**, as for Docker. Until then plain rules
  do not apply to it, and next to Docker the two can reach each other. `status` goes red.
- **If ufw's default routed policy is `allow`**, Podman's ports are open today and `install`
  closes the ones no rule allows. It warns first.
- **Your own `before.init`** needs the Podman part as well. Without it `install` wires Docker,
  leaves Podman alone, and says what to copy.
- `podman-docker`, the package that makes `docker` mean Podman, is recognised as Podman.
- On Ubuntu 22.04, containers on networks **you create** do not start, with or without this
  tool: its Podman writes CNI version 1.0.0 and its plugins only read up to 0.4.0.

Each of these paths is tested on every push, before and after an init boot:
`tests/podman-leg.sh`. → [testing.md](testing.md)
