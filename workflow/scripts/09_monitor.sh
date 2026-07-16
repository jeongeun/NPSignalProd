#!/bin/bash
# ============================================================================
# 09_monitor.sh
#
# One-shot monitoring report: condor_q summary, done/failed job counts,
# produced-output counts, and a peek at the most recently failed job logs.
# Safe to run repeatedly (e.g. `watch -n 60 ./09_monitor.sh`) or via
# `nohup ... &` loops.
# ============================================================================
set -uo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

JOBLIST="${CONDOR_DIR}/joblist.txt"
STATUS_DIR="${CONDOR_DIR}/status"

echo "================= $(date '+%Y-%m-%d %H:%M:%S') ================="

echo
echo "---- condor_q (this user) ----"
condor_q "${USER}" 2>&1 || echo "(condor_q failed / not reachable)"

echo
echo "---- condor_q summary counts ----"
condor_q "${USER}" -af JobStatus 2>/dev/null | sort | uniq -c | \
  awk '{s=$1; c=$2;
        st["1"]="Idle"; st["2"]="Running"; st["3"]="Removed";
        st["4"]="Completed"; st["5"]="Held"; st["6"]="TransferringOutput"; st["7"]="Suspended";
        printf "  %-18s %s\n", (st[c]?st[c]:c), s}'

if [ -f "${JOBLIST}" ]; then
  NTOTAL=$(wc -l < "${JOBLIST}")
else
  NTOTAL=0
fi

NDONE=0; NFAILED=0
if [ -d "${STATUS_DIR}" ]; then
  NDONE=$(find "${STATUS_DIR}" -name '*.done' 2>/dev/null | wc -l)
  NFAILED=$(find "${STATUS_DIR}" -name '*.failed' 2>/dev/null | wc -l)
fi
echo
echo "---- job status markers (${STATUS_DIR}) ----"
echo "  total planned jobs : ${NTOTAL}"
echo "  done               : ${NDONE}"
echo "  failed             : ${NFAILED}"
echo "  unaccounted        : $(( NTOTAL - NDONE - NFAILED ))  (still running / queued / never started)"

if [ "${NFAILED}" -gt 0 ]; then
  echo
  echo "---- most recent failed jobs (up to 10) ----"
  find "${STATUS_DIR}" -name '*.failed' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -10 | while read -r _ p; do
    jobtag="$(basename "${p}" .failed)"
    echo "  ${jobtag}"
  done
  echo "  -> see 10_resubmit_failed.sh to regenerate a submit file for these"
fi

echo
echo "---- produced output files per era/sample (vs expected) ----"
if [ -d "${OUTPUT_DIR}" ]; then
  for era in "${ERAS[@]}"; do
    [ -d "${OUTPUT_DIR}/${era}" ] || continue
    for sdir in "${OUTPUT_DIR}/${era}"/*/; do
      [ -d "${sdir}" ] || continue
      sample="$(basename "${sdir}")"
      n=$(find "${sdir}" -maxdepth 1 -name '*.root' 2>/dev/null | wc -l)
      printf "  %-12s %-55s %4d files\n" "${era}" "${sample}" "${n}"
    done
  done
else
  echo "  (no outputs yet: ${OUTPUT_DIR})"
fi
