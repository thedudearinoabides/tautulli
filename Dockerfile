# Tautulli, hardened and minimal, built from the upstream source of one exact
# release commit.
#
#   rootfs  a fresh Alpine root with only what Tautulli needs at run time
#           (python3, tzdata, the CA bundle, busybox). No package manager,
#           no compilers.
#   venv    the few Python packages Tautulli does not vendor (cryptography),
#           installed with uv from hash-pinned wheels into /opt/venv.
#   source  the release commit's source archive, verified against the
#           SHA-256 that CI computed when it resolved the release.
# The final image is FROM scratch with those three copied in.

FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf AS alpine

# Run-time root. Package versions come from the digest-pinned Alpine release
# branch. Exact package revisions are not pinned (DL3018) because Alpine
# removes old revisions from its mirrors when it ships a fix, which would
# break every build; the vulnerability gate in CI is the control instead.
# APK_REFRESH changes every CI run so this layer is never served stale from
# the build cache and each build picks up Alpine's latest security fixes.
# The Python standard library parts removed are ones a headless server never
# uses (pip bootstrap, IDLE, Tk, turtle, the test suite, pydoc topics).
# Byte-compiled caches (pyc) are left out to keep the image small. Only
# three accounts remain (root, nobody, tautulli), none with a login shell.
# The tautulli account (65532) is only the default; any UID/GID works with
# --user. /config/DOCKER tells Tautulli when no volume is mounted over
# /config, so it can warn that the data is not persistent.
FROM alpine AS rootfs
ARG APK_REFRESH=manual
# hadolint ignore=DL3018
RUN echo "apk refresh ${APK_REFRESH}" >/dev/null \
 && apk upgrade --no-cache \
 && apk add --no-cache --initdb --root /rootfs \
      --keys-dir /etc/apk/keys --repositories-file /etc/apk/repositories \
      alpine-baselayout-data alpine-release busybox ca-certificates-bundle \
      musl python3 tzdata '!pyc' \
 && apk upgrade --no-cache --root /rootfs \
      --keys-dir /etc/apk/keys --repositories-file /etc/apk/repositories \
 && rm -rf /rootfs/var/cache/apk /rootfs/etc/apk/cache \
 && for d in ensurepip idlelib turtledemo turtle.py tkinter test pydoc_data; do \
      rm -rf /rootfs/usr/lib/python3.*/"$d"; \
    done \
 && find /rootfs -name '__pycache__' -prune -exec rm -rf {} + \
 && printf '%s\n' 'root:x:0:0:root:/root:/sbin/nologin' \
      'nobody:x:65534:65534:nobody:/:/sbin/nologin' \
      'tautulli:x:65532:65532:tautulli:/config:/sbin/nologin' > /rootfs/etc/passwd \
 && printf '%s\n' 'root:x:0:' 'nobody:x:65534:' 'tautulli:x:65532:' > /rootfs/etc/group \
 && mkdir -p /rootfs/config /rootfs/tmp \
 && touch /rootfs/config/DOCKER \
 && chown -R 65532:65532 /rootfs/config \
 && chmod 1777 /rootfs/tmp

# Python packages Tautulli does not vendor. Same Alpine release and
# repositories as the run-time root, so the venv's interpreter is the one in
# the final image. Wheels only, every file checked against its hash.
FROM alpine AS venv
COPY --from=ghcr.io/astral-sh/uv:0.13.10@sha256:a3ea1357342c1a4bf9a0c53a3deb1b55379aefa037338d8113d5771efa01774f /uv /usr/local/bin/uv
COPY requirements.txt /tmp/requirements.txt
ENV UV_PYTHON_DOWNLOADS=never \
    UV_NO_CACHE=1
# hadolint ignore=DL3018
RUN apk add --no-cache python3 \
 && uv venv --python /usr/bin/python3 /opt/venv \
 && uv pip install --python /opt/venv/bin/python \
      --require-hashes --only-binary :all: -r /tmp/requirements.txt \
 && /opt/venv/bin/python -c 'import cryptography.x509, cryptography.hazmat.primitives.ciphers.aead' \
 && find /opt/venv -name '__pycache__' -prune -exec rm -rf {} + \
 && rm -f /opt/venv/bin/activate* /opt/venv/bin/deactivate*

# Upstream source of exactly the release commit. ADD refuses the download
# unless it matches the SHA-256 computed when CI resolved the release.
# Packaging files, tests and other install methods are dropped; version.txt
# and branch.txt are what Tautulli's version check reads.
FROM alpine AS source
ARG TAUTULLI_COMMIT
ARG TAUTULLI_SHA256
ADD --checksum=sha256:${TAUTULLI_SHA256} \
    https://github.com/Tautulli/Tautulli/archive/${TAUTULLI_COMMIT}.tar.gz /tautulli.tar.gz
RUN case "${TAUTULLI_COMMIT}" in \
      *[!0-9a-f]*|'') echo "bad commit: ${TAUTULLI_COMMIT}" >&2; exit 1 ;; \
    esac \
 && [ "${#TAUTULLI_COMMIT}" -eq 40 ] \
 && mkdir -p /x /app \
 && tar -xzof /tautulli.tar.gz -C /x \
 && mv "/x/Tautulli-${TAUTULLI_COMMIT}" /app/tautulli \
 && for f in .github contrib init-scripts package snap tests Dockerfile \
      start.sh start.bat requirements.txt requirements-dev.txt pytest.ini pylintrc; do \
      rm -rf "/app/tautulli/$f"; \
    done \
 && echo "${TAUTULLI_COMMIT}" > /app/tautulli/version.txt \
 && echo master > /app/tautulli/branch.txt \
 && chown -R 0:0 /app \
 && chmod -R a+rX,go-w /app

FROM scratch
ARG TAUTULLI_VERSION
ARG TAUTULLI_TAG
ARG TAUTULLI_COMMIT
ARG TAUTULLI_SHA256
COPY --from=rootfs /rootfs/ /
COPY --from=venv /opt/venv /opt/venv
COPY --from=source /app /app

LABEL org.opencontainers.image.title="Tautulli" \
      org.opencontainers.image.description="Hardened, minimal Tautulli image built from the upstream release source" \
      org.opencontainers.image.licenses="GPL-3.0-or-later" \
      org.opencontainers.image.version="${TAUTULLI_VERSION}" \
      io.github.tautulli.tag="${TAUTULLI_TAG}" \
      io.github.tautulli.commit="${TAUTULLI_COMMIT}" \
      io.github.tautulli.archive-sha256="${TAUTULLI_SHA256}"

ENV TAUTULLI_DOCKER=True \
    HOME=/config \
    TZ=UTC \
    PATH=/opt/venv/bin:/usr/bin:/bin:/usr/sbin:/sbin \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

USER 65532:65532
WORKDIR /app/tautulli
VOLUME ["/config"]
EXPOSE 8181

# /status needs no login. Uses busybox wget, so nothing extra is installed.
HEALTHCHECK --interval=60s --timeout=10s --start-period=90s --retries=3 \
  CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8181/status"]

ENTRYPOINT ["/opt/venv/bin/python3", "/app/tautulli/Tautulli.py"]
CMD ["--datadir", "/config", "--nolaunch"]
