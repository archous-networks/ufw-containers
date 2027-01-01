---
name: firewall-safety
description: Safety protocol for changing or testing firewall rules on a live host over SSH. Use when editing ufw/iptables/nftables rules, running the ufw-containers test suite, or doing anything that could sever the connection you are working over.
---

# Changing a firewall on the host you are connected to

The failure mode is losing access to the machine, with no way back except a console.
Everything below came from doing it wrong on a real host.

## Before you touch anything

1. **Confirm the break-glass path exists and works.**
   ```bash
   ls -l /usr/local/sbin/ufw-containers && /usr/local/sbin/ufw-containers rescue --help | head -1
   ```
   If there is no rescue path, create one *first*.
2. **Know how the current SSH rule is expressed**, so you can tell "restored" from
   "replaced with something more permissive":
   ```bash
   sudo sshd -T | grep '^port '                  # the real port; not always 22
   sudo iptables -S ufw-user-input
   sudo grep -- '^-A ufw-user-input' /etc/ufw/user.rules
   ```
   Read the whole chain, in order. The rule may name no port (`-i wg0 -j ACCEPT`), and an
   allow followed by a deny means something only in that order.
3. **Your existing session survives on conntrack.** It is not evidence that new
   connections work. Test a *new* connection, or you will discover the lockout later.

## While working

- **One mutator at a time.** Never run manual firewall commands while a test suite or
  another script is running. Concurrency here produces failures that look perfectly
  reproducible and are entirely fictitious.
- **Sample state after an operation finishes, not during.** A multi-step repair passes
  through states that look like a broken firewall.
- **Re-check preconditions after any suite run** — but know which way round it is now.
  `tests/run.sh` snapshots `/etc/ufw`, ufw's enabled state *and* the self-heal unit before
  the run and restores them after, printing a diff if anything does not match. So the trap
  has inverted: it used to be measuring an uninstalled tool, and it is now **re-installing
  over a host the restore already put back correctly**. Read what `run.sh` printed at the
  end before you change anything.
- **A restore that reports success is only as good as its fingerprint.** This one silently
  omitted the self-heal systemd unit and reported "host state matches the pre-suite
  snapshot" five times while the unit was gone. If you add state the suite can touch, add
  it to `fingerprint()` in the same change.

## Do not test on a host you care about when you do not have to

**On the ufw-containers maintenance host, run none of the suite, not even the legs below.**
It is a production box. Push and read CI instead; `tests/lint-*.sh` and
`tests/*-selftest.sh` are the only checks to run there. Upgrading the installed tool is a
live change too: `install --dry-run`, back up the binary, install it, run `install`, and
diff `iptables-save` and `ip6tables-save` before and after.

On a disposable machine, `tests/container-leg.sh <base-image> <nft|legacy>` runs the whole suite inside a
privileged container with its own systemd, its own Docker daemon and **its own network
namespace** — so nothing it does reaches the host's firewall, and it needs no marker
file. Prefer it to `tests/run.sh`.

Three things there are still host-wide, because they are not namespaced:

- `net.netfilter.nf_log_all_netns`, which the leg script sets to 1 and restores. Without
  it, netfilter `LOG` from a non-initial namespace is silently discarded.
- kernel modules (`ip_tables` and friends), which it loads and does not unload.
- the kernel ring buffer, which a leg reads. Two legs on one machine can pass on each
  other's log lines, which is why the script takes `/var/lock/ufw-containers-leg`.

After the suite, the same script runs three phases bats cannot: concurrency
(`leg-load.sh`), a rootless daemon beside the rootful one (`leg-rootless.sh`), and an
**init boot** (`leg-coldboot.sh` — a leg runs systemd as pid 1, so `docker restart`
re-runs every unit and re-evaluates ordering). They are skipped loudly if the suite
failed. `LEG_PHASES=coldboot` narrows them.

What a container cannot give you is the distro's **own kernel** (`tests/vm-leg.sh` does,
for Debian) or a real machine starting with a real NIC. For that, a real host and
`tests/cold-boot-check.sh`.

> If you write a "did we reboot?" check, **do not use `boot_id`**. It belongs to the
> runner's kernel and never changes across a container restart, so the assertion passes
> forever while testing nothing. Use a marker in `/run`, which is a `--tmpfs`.

## Verifying a filter actually filters

Rules existing is not the same as traffic being filtered.

- **Do not probe from the host itself.** Host → own-IP never traverses `FORWARD`, so it
  proves nothing about forwarded traffic.
- **Do not probe from a Docker container** if the thing under test exempts container
  subnets — the probe is exempted and the test passes regardless.
- **Use a network namespace on a veth pair.** It is not a Docker subnet and its traffic
  takes the same path an external client's does.

## Interpreting iptables output

- `iptables -S <chain>` prints `chain ... is incompatible, use 'nft' tool` both for a
  genuinely nft-native chain **and for a chain that does not exist**. Never branch on that
  string alone; require "present in `nft` AND unreadable by `iptables`".
- A rate-limited `LOG` rule will legitimately produce no line. Poll, do not assert once.

## If you lose access

From a console:
```bash
sudo ufw-containers rescue          # replays YOUR SSH rules first, then rebuilds ufw
sudo ufw-containers rescue --open   # last resort: firewall off
```
`rescue` invents no access: if ufw never had an SSH rule, only `--open` gets you in.
Then re-wire deliberately; a recovered host is usually left unfiltered on purpose.
