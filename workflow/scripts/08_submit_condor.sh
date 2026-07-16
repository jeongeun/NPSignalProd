#!/bin/bash
# ============================================================================
# 08_submit_condor.sh
#
# Submits the full production (all samples x all eras x all job indices).
# This is intentionally a SEPARATE, manual step from 07_make_condor_submit.sh
# so that generating the job list never accidentally launches Condor jobs.
#
# Requires typing "yes" to confirm, unless -y/--yes is given.
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

SUBMIT="${CONDOR_DIR}/submit.condor"
JOBLIST="${CONDOR_DIR}/joblist.txt"
ASSUME_YES=0
[ "${1:-}" = "-y" ] || [ "${1:-}" = "--yes" ] && ASSUME_YES=1

if [ ! -f "${SUBMIT}" ] || [ ! -f "${JOBLIST}" ]; then
  echo "ERROR: ${SUBMIT} or ${JOBLIST} not found. Run 07_make_condor_submit.sh first." >&2
  exit 1
fi

require_cvmfs
require_proxy

NJOBS=$(wc -l < "${JOBLIST}")
echo "About to submit ${NJOBS} Condor jobs from:"
echo "  ${SUBMIT}"
echo "This will run the FULL production for all samples/eras/job indices."
echo

if [ "${ASSUME_YES}" != "1" ]; then
  read -r -p "Type 'yes' to proceed: " ans
  if [ "${ans}" != "yes" ]; then
    echo "Aborted. Nothing submitted."
    exit 1
  fi
fi

condor_submit "${SUBMIT}"
