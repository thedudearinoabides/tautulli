# Tautulli, hardened

A small, hardened, multi-arch (linux/amd64, linux/arm64) container image of
[Tautulli](https://github.com/Tautulli/Tautulli), built on native runners (no
emulation) from the upstream source of each release, vulnerability-scanned,
signed and published to GHCR. Not affiliated with or supported by the
Tautulli project.

What is different from the upstream image:

- runs as an unprivileged user by default (UID 65532), and as any UID/GID you
  pass with `--user`; no root entrypoint, no `chown` at start
- works with a read-only root filesystem, all capabilities dropped and
  `no-new-privileges`; only `/config` and `/tmp` need to be writable
- `FROM scratch` with a fresh Alpine root containing only Python, tzdata,
  the CA bundle and busybox: no package manager, no compilers, no setuid
  files
- the source is pinned to the exact commit of the release tag and checked
  against its SHA-256 before it is used

## How the image is made

The [build workflow](.github/workflows/build.yaml), which calls the shared
[container-ci](https://github.com/thedudearinoabides/container-ci) pipeline, runs on every push, every
pull request, daily, and on demand:

1. Asks the GitHub API for the newest Tautulli release (drafts and
   pre-releases are skipped), resolves its tag to the commit it points to
   (following annotated tags), downloads the source archive of exactly that
   commit and records its SHA-256. Version, commit and checksum are
   validated first ([resolve-release.sh](scripts/resolve-release.sh)).
2. Builds the image ([Dockerfile](Dockerfile)). The Dockerfile downloads the
   same archive again with `ADD --checksum`, so the build fails unless it is
   byte for byte the archive that was resolved. The few Python packages
   Tautulli does not vendor (cryptography and its dependencies) are installed
   with [uv](https://github.com/astral-sh/uv) from hash-pinned wheels
   ([requirements.txt](requirements.txt)) into `/opt/venv`. Tautulli's own
   code is not modified; its tests and packaging files are left out.
3. **Fails the run if Trivy finds any fixable vulnerability rated MEDIUM or
   higher outside Tautulli's own source tree.** Tautulli ships most of its
   Python libraries inside its source (`lib/`, listed in
   [.trivy-vendor-paths](.trivy-vendor-paths)), and those only change with a
   new Tautulli release, so they do not block the build; they are still
   scanned and reported. Everything this repository adds (Alpine packages,
   the venv) does block.
4. Runs the image with the hardened options below, an unprivileged UID and an
   empty `/config`, and waits for the web UI. A runtime report (processes and
   users, listening sockets, setuid files, packages, size) goes to the run
   summary and the `trivy-report-*` artifact.
5. On `main` only, in a protected environment: pushes each architecture by
   digest with an SPDX SBOM attestation and a signed vulnerability
   attestation, then tags the multi-arch manifest and signs it with Sigstore
   (keyless, tied to this repository's workflow).

Each architecture builds on its own native GitHub runner (`ubuntu-24.04` and
`ubuntu-24.04-arm`). A failed run never touches the tags already published.
On the daily schedule, if the newest release is already published, nothing
is rebuilt: the published image is rescanned with the latest vulnerability
database instead.

## Tags

| Tag | Meaning |
|---|---|
| `latest` | newest Tautulli release |
| `<major>` e.g. `2` | newest release in that major version |
| `<version>` e.g. `2.19.1` | that release |
| `<version>-<yyyymmdd>` | immutable build of that day, for pinning and rollback |

Image labels record the upstream release: `io.github.tautulli.tag`,
`io.github.tautulli.commit` and `io.github.tautulli.archive-sha256`.

## Verify before running

```sh
cosign verify ghcr.io/thedudearinoabides/tautulli:latest \
  --certificate-identity-regexp '^https://github\.com/thedudearinoabides/container-ci/\.github/workflows/image\.yaml@' \
  --certificate-github-workflow-repository thedudearinoabides/tautulli \
  --certificate-github-workflow-ref refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

SBOM attestation (GitHub artifact attestations):

```sh
gh attestation verify oci://ghcr.io/thedudearinoabides/tautulli:latest \
  --repo thedudearinoabides/tautulli --predicate-type https://spdx.dev/Document/v2.3
```

Upstream release the image was built from:

```sh
docker buildx imagetools inspect ghcr.io/thedudearinoabides/tautulli:latest \
  --format '{{json .Image}}' | jq '."linux/amd64".config.Labels'
```

## Run

```sh
docker run -d --name tautulli \
  --user 99:100 \
  --read-only \
  --cap-drop ALL \
  --security-opt no-new-privileges \
  --tmpfs /tmp \
  -v /path/to/tautulli/config:/config \
  -p 8181:8181 \
  -e TZ=America/New_York \
  --restart unless-stopped \
  ghcr.io/thedudearinoabides/tautulli:latest
```

or with Compose:

```yaml
services:
  tautulli:
    image: ghcr.io/thedudearinoabides/tautulli:latest
    user: "99:100"
    read_only: true
    cap_drop: [ALL]
    security_opt: [no-new-privileges:true]
    tmpfs: [/tmp]
    volumes:
      - /path/to/tautulli/config:/config
    ports:
      - "8181:8181"
    environment:
      TZ: America/New_York
    restart: unless-stopped
```

- `/config` must be writable by the UID/GID you run as (for example
  `chown -R 99:100 /path/to/tautulli/config`). It holds the database, the
  config file, logs, backups and the cache.
- The web UI is on port 8181. The health check calls `/status` on
  `127.0.0.1:8181` over HTTP; if you turn on Tautulli's built-in HTTPS or
  change its HTTP root, the container will report unhealthy.
- `TAUTULLI_DOCKER=True` is set, so Tautulli's self-updater is off; update
  by pulling a newer image. Restarting from the Tautulli UI works (the
  process re-executes itself in place).
- Coming from the upstream or another image: stop it, point `/config` at
  the same directory, `chown` it to your UID/GID, start this one. `PUID`
  and `PGID` are not used; use `--user` instead.

## Known vulnerabilities

Every image is scanned in full, including Tautulli's own source and the
libraries it vendors, and the results are published so you can decide for
yourself:

- each run's summary has a table of findings by severity, split into
  Tautulli's source tree and everything else;
- the repository's **Security** tab lists every finding;
- every published image carries a signed vulnerability attestation:

  ```sh
  cosign verify-attestation --type vuln \
    --certificate-identity-regexp '^https://github\.com/thedudearinoabides/container-ci/\.github/workflows/image\.yaml@' \
    --certificate-github-workflow-repository thedudearinoabides/tautulli \
    --certificate-oidc-issuer https://token.actions.githubusercontent.com \
    ghcr.io/thedudearinoabides/tautulli:latest | jq -r .payload | base64 -d | jq .predicate
  ```

Findings in Tautulli's vendored libraries (`/app/tautulli/lib`) can only be
fixed by a Tautulli release, so they are reported but do not block a
release. Fixable findings anywhere else do.

## License

The build files in this repository are provided as they are. Tautulli is
licensed under the GNU GPL v3; its source and license are included in the
image under `/app/tautulli`.
