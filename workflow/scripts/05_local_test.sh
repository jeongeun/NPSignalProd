#!/bin/bash
# ============================================================================
# 05_local_test.sh
#
# Runs ONE sample, ONE era, a SMALL number of events through all 4 steps,
# locally (no Condor), to be verified before any Condor submission.
#
# Env overrides (all optional):
#   TEST_ERA          default: 2022preEE
#   TEST_PROCESS       default: WprimeToMuNu
#   TEST_KR            default: (first available for TEST_PROCESS)
#   TEST_NEVENTS       default: 20
#   KEEP_INTERMEDIATE  default: 0 (set to 1 to inspect intermediate files)
#
# Usage:
#   ./05_local_test.sh
#   TEST_ERA=2023 TEST_PROCESS=WprimeToENu TEST_KR=1p0 TEST_NEVENTS=10 ./05_local_test.sh
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

: "${TEST_ERA:=2022preEE}"
: "${TEST_PROCESS:=WprimeToMuNu}"
: "${TEST_KR:=}"
: "${TEST_NEVENTS:=20}"

MANIFEST="${MANIFEST_DIR}/gridpacks.tsv"
if [ ! -f "${MANIFEST}" ]; then
  echo "ERROR: manifest not found (${MANIFEST}). Run 01_discover_gridpacks.sh first." >&2
  exit 1
fi

if [ -n "${TEST_KR}" ]; then
  ROW="$(awk -F'\t' -v p="${TEST_PROCESS}" -v k="${TEST_KR}" '$1==p && $3==k {print; exit}' "${MANIFEST}")"
else
  ROW="$(awk -F'\t' -v p="${TEST_PROCESS}" '$1==p {print; exit}' "${MANIFEST}")"
fi

if [ -z "${ROW}" ]; then
  echo "ERROR: no gridpack found in manifest for process=${TEST_PROCESS} kR=${TEST_KR:-<any>}" >&2
  exit 1
fi

SAMPLE_TAG="$(echo "${ROW}" | cut -f4)"
GRIDPACK_PATH="$(echo "${ROW}" | cut -f5)"

log "Local test selection:"
log "  era         = ${TEST_ERA}"
log "  sample_tag  = ${SAMPLE_TAG}"
log "  gridpack    = ${GRIDPACK_PATH}"
log "  nevents     = ${TEST_NEVENTS}"

TS="$(date '+%Y%m%d_%H%M%S')"
TEST_WORKDIR="${TEST_DIR}/scratch/${TEST_ERA}_${SAMPLE_TAG}_${TS}"
TEST_OUTDIR="${TEST_DIR}/outputs"

START=$(date +%s)
set +e
OUT_PATH=$("${SCRIPT_DIR}/03_run_chain.sh" \
  --era "${TEST_ERA}" \
  --sample-tag "${SAMPLE_TAG}" \
  --process "${TEST_PROCESS}" \
  --gridpack "${GRIDPACK_PATH}" \
  --nevents "${TEST_NEVENTS}" \
  --jobidx 0 \
  --workdir "${TEST_WORKDIR}" \
  --outdir "${TEST_OUTDIR}" \
  --jobkind validation \
  --keep-intermediate)
RC=$?
set -e
END=$(date +%s)

echo
echo "================================================================"
echo "Local test finished in $((END-START))s with exit code ${RC}"
echo "================================================================"

if [ "${RC}" -ne 0 ]; then
  echo "LOCAL TEST FAILED. See log: ${LOG_DIR}/${TEST_ERA}/${SAMPLE_TAG}/job0000.log"
  echo "Intermediate files kept at (KEEP_INTERMEDIATE was forced on for the test): ${TEST_WORKDIR}"
  exit 1
fi

echo "Produced: ${OUT_PATH}"
"${SCRIPT_DIR}/04_validate_output.sh" "${OUT_PATH}" --deep

echo
echo "---- resource usage per step (wall time, peak RSS) ----"
RES_LOG="$(find "${TEST_WORKDIR}" -maxdepth 1 -name resource_usage.log 2>/dev/null || true)"
if [ -z "${RES_LOG}" ]; then
  RES_LOG="${LOG_DIR}/${TEST_ERA}/${SAMPLE_TAG}/job0000.resource_usage.log"
fi
[ -f "${RES_LOG}" ] && cat "${RES_LOG}" || echo "(resource_usage.log not found; check ${TEST_WORKDIR})"

echo
echo "LOCAL TEST PASSED."
echo "Intermediate files were kept at: ${TEST_WORKDIR}"
echo "  (remove manually once you are done inspecting them, or re-run without KEEP_INTERMEDIATE)"
echo "Use the timing/memory numbers above to tune NTHREADS / REQUEST_MEMORY_MB / REQUEST_DISK_KB"
echo "in 00_config.sh (or via environment) before running 07_make_condor_submit.sh."
