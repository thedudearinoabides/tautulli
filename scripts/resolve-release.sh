#!/usr/bin/env bash
# Find the newest stable Tautulli release, pin it to the exact commit its tag
# points to, download the source archive of that commit and checksum it.
# Prints version, major, tag, commit, url and sha256 as GitHub Actions
# outputs. The Dockerfile downloads the same URL again and refuses it unless
# the SHA-256 matches (ADD --checksum).
# Needs: gh (authenticated with GH_TOKEN), curl, sha256sum.
set -euo pipefail

REPO="Tautulli/Tautulli"

# Newest release that is neither a draft nor a pre-release.
tag="$(gh api "repos/${REPO}/releases/latest" --jq 'select(.draft == false and .prerelease == false) | .tag_name')"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "bad or missing release tag: '$tag'" >&2; exit 1; }
version="${tag#v}"
major="${version%%.*}"

# Tag -> commit. Annotated tags point to a tag object first; follow it.
read -r type sha < <(gh api "repos/${REPO}/git/ref/tags/${tag}" --jq '"\(.object.type) \(.object.sha)"')
for _ in 1 2 3; do
  [ "$type" = tag ] || break
  read -r type sha < <(gh api "repos/${REPO}/git/tags/${sha}" --jq '"\(.object.type) \(.object.sha)"')
done
[ "$type" = commit ] || { echo "tag ${tag} does not resolve to a commit (got ${type})" >&2; exit 1; }
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "bad commit SHA: '$sha'" >&2; exit 1; }
commit="$sha"

url="https://github.com/${REPO}/archive/${commit}.tar.gz"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
curl -fsSL --retry 5 --retry-delay 5 -o "$tmp" "$url"
sha256="$(sha256sum "$tmp" | cut -d' ' -f1)"
[[ "$sha256" =~ ^[0-9a-f]{64}$ ]] || { echo "bad sha256: '$sha256'" >&2; exit 1; }

# The archive must really be that commit: its top directory is
# Tautulli-<commit>/ and it must contain Tautulli.py.
tar -tzf "$tmp" "Tautulli-${commit}/Tautulli.py" >/dev/null \
  || { echo "archive does not contain Tautulli-${commit}/Tautulli.py" >&2; exit 1; }

{
  echo "version=$version"
  echo "major=$major"
  echo "tag=$tag"
  echo "commit=$commit"
  echo "url=$url"
  echo "sha256=$sha256"
} | tee -a "${GITHUB_OUTPUT:-/dev/stdout}"
