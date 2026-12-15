#!/usr/bin/env bash
#
# Run one kas command for .github/workflows/build.yaml, checkpointing sstate to
# GHCR while it runs and stopping it before the job's time limit.
#
# Usage: yocto-build.sh <checkpoint-tag> <kas args...>
#   e.g. yocto-build.sh sstate-kernel shell kas.yml:.github/kas-ci.yml -c "bitbake linux-sophgo"
#
# A cold build of the whole image does not fit in one 6-hour job. Rather than
# let GitHub kill the job (which skips the cache save, throwing the work away),
# the build gets a budget (YOCTO_BUILD_BUDGET_MINUTES, default 290) and is
# interrupted with SIGINT when it runs out; bitbake finishes its running tasks
# and exits, the job's save step pushes the sstate, and re-running the
# workflow carries on from there. The job still fails, so a budget-limited
# run is never mistaken for a finished one.

set -uo pipefail

tag="${1:?usage: yocto-build.sh <checkpoint-tag> <kas args...>}"
shift

budget="${YOCTO_BUILD_BUDGET_MINUTES:-290}"
interval="${CACHE_CHECKPOINT_INTERVAL_SECONDS:-1200}"

checkpoint_pid=""
if [ "${CACHE_ENABLED:-false}" = "true" ]; then
  (while sleep "${interval}"; do
     bash "${GITHUB_WORKSPACE}/.github/scripts/yocto-cache.sh" save "${tag}" || true
   done) &
  checkpoint_pid=$!
fi
cleanup() { [ -n "${checkpoint_pid}" ] && kill "${checkpoint_pid}" 2>/dev/null || true; }
trap cleanup EXIT

echo "kas $* (budget ${budget} min)"
timeout --signal=INT --kill-after=20m "${budget}m" kas "$@"
rc=$?

df -h "${KAS_BUILD_DIR:-.}" || true

if [ "${rc}" -eq 124 ] || [ "${rc}" -eq 130 ]; then
  echo "::warning::Build budget of ${budget} min used up; sstate is saved by the next step. Re-run the workflow to continue the build."
  exit 1
fi
exit "${rc}"
