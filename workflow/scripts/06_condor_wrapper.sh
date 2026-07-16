#!/bin/bash
# ============================================================================
# 06_condor_wrapper.sh <era> <sample_tag> <process> <gridpack_path> <jobidx> <nevents> <jobkind> [attempt]
#
# This is the HTCondor executable: it runs the full chain for ONE
# (era, sample, job index) and leaves a status marker so 09_monitor.sh and
# 10_resubmit_failed.sh can find failed/missing jobs cheaply without
# re-deriving anything.
#
# jobkind must be one of validation|pilot|production|retry (see
# compute_seed() in 00_config.sh); attempt defaults to 0 and is only bumped
# by 10_resubmit_failed.sh when re-queuing the same jobidx, so a retry never
# reuses the seed of the attempt it is replacing.
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

ERA="${1:?era}"
SAMPLE_TAG="${2:?sample_tag}"
PROCESS="${3:?process}"
GRIDPACK_PATH="${4:?gridpack_path}"
JOBIDX="${5:?jobidx}"
NEVENTS="${6:?nevents}"
JOBKIND="${7:?jobkind}"
ATTEMPT="${8:-0}"

JOBIDX4=$(printf '%04d' "${JOBIDX}")
JOBTAG="${ERA}_${SAMPLE_TAG}_job${JOBIDX4}"

STATUS_DIR="${CONDOR_DIR}/status"
mkdir -p "${STATUS_DIR}"
rm -f "${STATUS_DIR}/${JOBTAG}.done" "${STATUS_DIR}/${JOBTAG}.failed"

# Prefer the scratch dir Condor gives the job; fall back to local /tmp.
if [ -n "${_CONDOR_SCRATCH_DIR:-}" ] && [ -d "${_CONDOR_SCRATCH_DIR}" ]; then
  JOB_SCRATCH_BASE="${_CONDOR_SCRATCH_DIR}"
else
  JOB_SCRATCH_BASE="/tmp/${USER}/wprime_scratch"
fi
WORKDIR="${JOB_SCRATCH_BASE}/${JOBTAG}"

echo "[condor_wrapper] host=$(hostname) jobtag=${JOBTAG} workdir=${WORKDIR}"
echo "[condor_wrapper] started $(date)"

RC=0
"${SCRIPT_DIR}/03_run_chain.sh" \
  --era "${ERA}" \
  --sample-tag "${SAMPLE_TAG}" \
  --process "${PROCESS}" \
  --gridpack "${GRIDPACK_PATH}" \
  --nevents "${NEVENTS}" \
  --jobidx "${JOBIDX}" \
  --workdir "${WORKDIR}" \
  --outdir "${OUTPUT_DIR}" \
  --jobkind "${JOBKIND}" \
  --attempt "${ATTEMPT}" \
  || RC=$?

if [ "${RC}" -eq 0 ]; then
  touch "${STATUS_DIR}/${JOBTAG}.done"
  echo "[condor_wrapper] ${JOBTAG} DONE"
else
  touch "${STATUS_DIR}/${JOBTAG}.failed"
  echo "[condor_wrapper] ${JOBTAG} FAILED (rc=${RC})"
fi

# best-effort local scratch cleanup if we fell back to /tmp (Condor cleans
# its own scratch dir automatically on job exit)
if [ "${JOB_SCRATCH_BASE}" != "${_CONDOR_SCRATCH_DIR:-__none__}" ] && [ "${KEEP_INTERMEDIATE}" != "1" ]; then
  rm -rf "${WORKDIR}" 2>/dev/null || true
fi

exit "${RC}"
