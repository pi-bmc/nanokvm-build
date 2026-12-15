#!/usr/bin/env bash
# Publish the image job's artifacts as a GitHub release.
#
#   publish-release.sh <dir>
#
# <dir> holds the downloaded nanokvm-sd-image artifact. What gets published
# depends on the ref that was built:
#
#   refs/tags/v*            a release named after the tag, with generated
#                           notes; a tag with a "-" (v1.2.0-rc1) is marked
#                           as a prerelease
#   the default branch      the rolling "edge" prerelease, replaced on every
#                           build so it always points at the newest commit
#
# Needs GH_TOKEN (contents: write) and GH_REPO. Releases made with the
# workflow's GITHUB_TOKEN do not start new workflow runs, so publishing a tag
# here cannot loop back into the build.
set -euo pipefail

dir="${1:?usage: publish-release.sh <artifact-dir>}"
: "${GITHUB_REF:?}" "${GITHUB_SHA:?}" "${GH_REPO:?}"
EDGE_TAG="${EDGE_TAG:-edge}"

# The artifact keeps the deploy dir's machine subfolder; flatten it so the
# release assets are plain file names.
mapfile -t files < <(find "${dir}" -type f | sort)
if [ "${#files[@]}" -eq 0 ]; then
  echo "::error::no files under ${dir} to publish"
  exit 1
fi

sums="${RUNNER_TEMP:-/tmp}/SHA256SUMS"
(for f in "${files[@]}"; do
  (cd "$(dirname "${f}")" && sha256sum "$(basename "${f}")")
done) > "${sums}"
cat "${sums}"
files+=("${sums}")

run_url="${GITHUB_SERVER_URL:-https://github.com}/${GH_REPO}/actions/runs/${GITHUB_RUN_ID:-}"
short="${GITHUB_SHA:0:7}"

case "${GITHUB_REF}" in
  refs/tags/v*)
    tag="${GITHUB_REF#refs/tags/}"
    flags=(--verify-tag --generate-notes --title "NanoKVM ${tag}")
    case "${tag}" in *-*) flags+=(--prerelease) ;; esac
    if gh release view "${tag}" >/dev/null 2>&1; then
      # A rerun of the same tag: refresh the assets, keep the notes.
      gh release upload "${tag}" "${files[@]}" --clobber
    else
      gh release create "${tag}" "${files[@]}" "${flags[@]}"
    fi
    ;;
  refs/heads/*)
    branch="${GITHUB_REF#refs/heads/}"
    # Drop the previous edge release and its tag, then recreate both on this
    # commit, so stale assets never linger next to new ones.
    gh release delete "${EDGE_TAG}" --cleanup-tag --yes 2>/dev/null || true
    gh release create "${EDGE_TAG}" "${files[@]}" \
      --target "${GITHUB_SHA}" \
      --prerelease \
      --title "Edge build (${branch} @ ${short})" \
      --notes "Automated build of \`${branch}\` at ${GITHUB_SHA}. Replaced by every push to \`${branch}\`; use a versioned release for anything you need to keep.

Built by ${run_url}

Flash \`*.wic.xz\` to a microSD card (\`bmaptool copy\` with the matching \`.wic.bmap\` is fastest); install \`*.update.tar.gz\` on a running board with \`nanokvm-update\`."
    ;;
  *)
    echo "::error::don't know how to publish ${GITHUB_REF}"
    exit 1
    ;;
esac
