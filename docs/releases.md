# Releases, and verifying a download

## Why not to install from `main`

The README used to say:

```bash
curl -fsSL https://raw.githubusercontent.com/.../main/ufw-containers | sudo install ...
```

That fetches **whatever commit happens to be at the tip of `main` at that instant**. If
you run it during a push you get an arbitrary intermediate state — possibly a commit
between "stanza written" and "stanza verified" — on a tool whose job is to rewrite your
firewall. Nothing warns you, because from curl's point of view nothing went wrong.

A release is a fixed set of bytes that cannot change under you.

```bash
# latest release — moves forward when we publish, never mid-push
curl -fsSL https://github.com/archous-networks/ufw-containers/releases/latest/download/ufw-containers \
  | sudo install -m 0755 /dev/stdin /usr/local/sbin/ufw-containers

# a pinned version — these bytes, permanently
curl -fsSL https://github.com/archous-networks/ufw-containers/releases/download/v2.1.0/ufw-containers \
  | sudo install -m 0755 /dev/stdin /usr/local/sbin/ufw-containers
```

> **Dev branches solve the developer's problem. Releases solve the user's.** The question
> here was never "how do we keep unfinished work off `main`" — it was "what does a
> customer get when they curl". Those have different answers, and this is the second.

## Verify before you install

```bash
cd "$(mktemp -d)"
base=https://github.com/archous-networks/ufw-containers/releases/latest/download
curl -fsSLO $base/ufw-containers
curl -fsSLO $base/SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS        # must print: ufw-containers: OK
less ufw-containers
sudo install -m 0755 ufw-containers /usr/local/sbin/ufw-containers
```

**What a checksum does and does not buy you.** It proves the bytes you fetched are the
bytes we published — it catches a truncated download, a mangled proxy, a stale CDN copy.
It does **not** prove who published them: anyone who could replace the artifact could
replace `SHA256SUMS` beside it. That needs a signature, and there is not one yet. Saying
so is the point; a checksum presented as provenance is worse than no checksum, because
it answers a question nobody asked while looking like it answered the real one.

## What a release guarantees

The artifact is attached by `.github/workflows/release.yml`, and the publish job
`needs:` a full, green test matrix for exactly the files being released: the lint job, **five** native `bats` legs, **twelve distro
legs** (the whole suite inside a real Debian or Ubuntu release, on both iptables
backends), **eight Podman legs** and **eight VM legs** (the suite on each Debian release's own kernel). The five native legs span both IPv6
configurations, both iptables backends and both pinned runner images, with a
same-configuration pair across the two images so the kernel is an isolated axis.
**The artifact cannot exist unless every leg was green** — shellcheck, the pure-logic
gates, and every native, distro, Podman and VM leg including iptables-legacy.

Normally that run is the pull request's. The merge and the tag have the same files, so they
reuse its result instead of repeating it. `tests/reuse-run.sh` decides, by the git *tree*:
if one file differs, the run is older than six days, it came from a fork, or GitHub does not
answer, everything runs again. `tests/reuse-selftest.sh` proves it refuses each of those.

The coverage job runs in that matrix too but is `continue-on-error`, deliberately: it is
advisory, and a release should not be blocked by a number no threshold is set against.

That workflow *calls* `test.yml` rather than repeating its steps. A release pipeline with
its own slightly-different checks is one that eventually ships something `main` would
have rejected.

It also re-checks that the tag and `VERSION` agree (`tests/lint-version.sh`). Those are
three copies of one fact — the tag, `VERSION`, and the version baked into the installed
stanza — and the stanza's copy is the operationally important one: `status` reads it to
report which version wired a host, and warns when the binary has since been replaced.
Shipping `v1.0.0` containing `0.9.0` makes that report lie in both directions.

## Cutting a release

```bash
# 1. VERSION in ufw-containers is the version you are about to tag
tests/lint-version.sh vX.Y.Z

# 2. tag it
git tag -a vX.Y.Z -m 'vX.Y.Z'
git push origin vX.Y.Z
```

The workflow needs a full green matrix for these files (the pull request's, or a new run), then publishes `ufw-containers` and `SHA256SUMS`. If any
leg fails, the tag exists but **no artifact does** — which is the correct outcome, and
visible rather than silent.

`workflow_dispatch` always runs the full matrix again. It can also publish an existing tag, for the case where the
release step itself failed after a green matrix. **Start it from the tag, not from
`main`** (`gh workflow run release.yml --ref vX.Y.Z -f tag=vX.Y.Z`): the gates test the
ref the run starts from, and the publish job refuses if that is not the tag.

Each release also carries the same file as `ufw-docker`, its name before 2.0.0, so that
older install links keep working. Use `sha256sum -c --ignore-missing SHA256SUMS`, since
you will normally have downloaded only one of the two.

## Upgrading an installed host

Fetch the new file and **re-run `install`** — see [operations.md](operations.md). The
trap worth repeating: curling the new binary *without* re-running `install` leaves a new
binary enforcing the previous version's stanza. `status` flags that mismatch, which is
exactly why the stanza records the version that wrote it.
