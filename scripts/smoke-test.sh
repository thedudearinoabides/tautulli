#!/usr/bin/env bash
# Run the built image the way it is meant to be run (hardened options from
# the README, an unprivileged UID that is not the image default, an empty
# /config) and wait for the Tautulli web UI. Then write a runtime report:
# what runs and as whom, what listens, what has elevated rights, how big the
# image is.
# Usage: smoke-test.sh <image>
set -euo pipefail

image="$1"
name="tautulli-smoke"
report="runtime-report.md"
port=18181

config="$(mktemp -d)"
chmod 0777 "$config"
cleanup() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  sudo rm -rf "$config" 2>/dev/null || rm -rf "$config" || true
}
trap cleanup EXIT

docker rm -f "$name" >/dev/null 2>&1 || true
docker run -d --name "$name" \
  --read-only \
  --cap-drop ALL \
  --security-opt no-new-privileges \
  --user 1000:1000 \
  --tmpfs /tmp \
  -v "$config":/config \
  -p 127.0.0.1:${port}:8181 \
  "$image" >/dev/null

deadline=$((SECONDS + 180))
until code="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${port}/")" && [[ "$code" =~ ^(200|301|302|303|307|308)$ ]]; do
  if ! docker inspect -f '{{.State.Running}}' "$name" | grep -q true; then
    echo "container exited" >&2; docker logs --tail 200 "$name" >&2; exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "web UI did not answer within 3 minutes (last HTTP code: ${code:-none})" >&2
    docker logs --tail 200 "$name" >&2
    exit 1
  fi
  sleep 3
done
elapsed=$SECONDS
echo "web UI answered HTTP $code after ${elapsed}s"

# The status endpoint the HEALTHCHECK uses must answer too, from inside.
status="$(docker exec "$name" wget -q -O - http://127.0.0.1:8181/status)"
echo "status: $status"
grep -q '"result": *"success"' <<<"$status" || { echo "unexpected /status answer" >&2; exit 1; }

# Nothing outside /config and /tmp may have been written.
changed="$(docker diff "$name" | grep -vE '^[ACD] /(config|tmp)(/|$)' || true)"

# Tautulli must not log errors on a clean start.
errors="$(docker logs "$name" 2>&1 | grep -E ' - (ERROR|CRITICAL) +:: ' || true)"

x() { docker exec "$name" sh -c "$1" 2>/dev/null || true; }
size="$(docker image inspect -f '{{.Size}}' "$image")"
{
  echo "### Runtime report ($(x 'uname -m'))"
  echo
  echo "- run with: \`--read-only --cap-drop ALL --security-opt no-new-privileges --user 1000:1000 --tmpfs /tmp -v <empty dir>:/config\`"
  echo "- web UI: HTTP ${code} after ${elapsed}s; \`/status\`: \`${status}\`"
  echo "- image size (uncompressed): $((size / 1024 / 1024)) MiB"
  echo "- writes outside /config and /tmp: ${changed:-none}"
  echo "- errors in the log: ${errors:-none}"
  echo
  echo "<details><summary>Processes and users</summary>"; echo; echo '```'
  x "ps -o user,pid,args"
  echo; x "id"
  echo '```'; echo "</details>"
  echo "<details><summary>Capabilities of PID 1</summary>"; echo; echo '```'
  x "grep -E '^(Cap(Inh|Prm|Eff|Bnd|Amb)|NoNewPrivs)' /proc/1/status"
  echo '```'; echo "</details>"
  echo "<details><summary>Listening sockets</summary>"; echo; echo '```'
  x "netstat -lntu"
  echo '```'; echo "</details>"
  echo "<details><summary>setuid / setgid files</summary>"; echo; echo '```'
  found="$(x "find / -xdev -perm /6000 -type f 2>/dev/null")"
  echo "${found:-none}"
  echo '```'; echo "</details>"
  echo "<details><summary>Accounts with a login shell</summary>"; echo; echo '```'
  shells="$(x "awk -F: '\$7 !~ /(nologin|false)\$/ {print \$1\":\"\$7}' /etc/passwd")"
  echo "${shells:-none}"
  echo '```'; echo "</details>"
  echo "<details><summary>Installed Alpine packages</summary>"; echo; echo '```'
  x "awk -F: '/^P:/{p=\$2} /^V:/{print p\" \"\$2}' /lib/apk/db/installed"
  echo '```'; echo "</details>"
  echo "<details><summary>Python packages in /opt/venv</summary>"; echo; echo '```'
  x "ls /opt/venv/lib/python3*/site-packages | grep dist-info"
  echo '```'; echo "</details>"
  echo "<details><summary>Disk use</summary>"; echo; echo '```'
  # One du per directory, run inside the container, so shared paths are not
  # left out of later totals.
  x "for d in /usr/lib /usr/lib/python3.* /usr/share /opt/venv /app/tautulli /app/tautulli/lib /app/tautulli/data; do du -sh \"\$d\"; done"
  echo '```'; echo "</details>"
  echo "<details><summary>Files written to /config</summary>"; echo; echo '```'
  x "find /config -maxdepth 2 | sort"
  echo '```'; echo "</details>"
} > "$report"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then cat "$report" >> "$GITHUB_STEP_SUMMARY"; fi

if [ -n "$changed" ]; then
  echo "files changed outside /config and /tmp:" >&2; echo "$changed" >&2; exit 1
fi
if [ -n "$errors" ]; then
  echo "Tautulli logged errors:" >&2; echo "$errors" >&2; exit 1
fi
