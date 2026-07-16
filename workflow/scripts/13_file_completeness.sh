#!/bin/bash
# ============================================================================
# 13_file_completeness.sh
#
# Per-sample "how many output NanoAODSIM files are actually on disk vs.
# expected" report -- one line per era/sample, e.g.:
#
#   2022preEE    WprimeToENu_M-6400_kR-0p01_LO_NNPDF31nnlo               60/60  100%  DONE
#   2023         WprimeToMuNu_M-6400_kR-5p0_LO_NNPDF31nnlo               35/60   58%
#
# "expected" is the number of unique jobidx rows for that (era, sample_tag)
# in the master joblist.txt (falls back to 60 if joblist.txt is missing).
# "files" is a plain count of *.root under outputs/<era>/<sample>/ (the
# .info.txt / .edmDumpEventContent.txt sidecars and NANOEDM/ subdir don't
# match the *.root glob, so they're not double-counted).
#
# Safe to run repeatedly, e.g.:
#   watch -n 60 ./13_file_completeness.sh
#
# Add SHOW_ALL=0 to only print incomplete samples.
# ============================================================================
set -uo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

: "${SHOW_ALL:=1}"

JOBLIST="${CONDOR_DIR}/joblist.txt"

echo "================= $(date '+%Y-%m-%d %H:%M:%S') ================="
printf "%-12s %-55s %10s %6s  %s\n" "ERA" "SAMPLE" "FILES" "PCT" "STATUS"
echo "--------------------------------------------------------------------------------------------------"

GRAND_FILES=0
GRAND_EXPECTED=0
N_INCOMPLETE=0

for era in "${ERAS[@]}"; do
  [ -d "${OUTPUT_DIR}/${era}" ] || continue
  for sdir in "${OUTPUT_DIR}/${era}"/*/; do
    [ -d "${sdir}" ] || continue
    sample="$(basename "${sdir}")"

    nfiles=$(find "${sdir}" -maxdepth 1 -name '*.root' 2>/dev/null | wc -l)

    expected=60
    if [ -f "${JOBLIST}" ]; then
      n=$(awk -F',' -v e="${era}" -v s="${sample}" '$1==e && $2==s' "${JOBLIST}" | wc -l)
      [ "${n}" -gt 0 ] && expected="${n}"
    fi

    pct=0
    [ "${expected}" -gt 0 ] && pct=$(( 100 * nfiles / expected ))

    status=""
    if [ "${nfiles}" -ge "${expected}" ] && [ "${expected}" -gt 0 ]; then
      status="DONE"
    fi

    if [ "${SHOW_ALL}" = "1" ] || [ -z "${status}" ]; then
      printf "%-12s %-55s %10s %5d%%  %s\n" "${era}" "${sample}" "${nfiles}/${expected}" "${pct}" "${status}"
    fi

    GRAND_FILES=$((GRAND_FILES + nfiles))
    GRAND_EXPECTED=$((GRAND_EXPECTED + expected))
    [ -z "${status}" ] && N_INCOMPLETE=$((N_INCOMPLETE + 1))
  done
done

echo "--------------------------------------------------------------------------------------------------"
GRAND_PCT=0
[ "${GRAND_EXPECTED}" -gt 0 ] && GRAND_PCT=$(( 100 * GRAND_FILES / GRAND_EXPECTED ))
printf "%-12s %-55s %10s %5d%%  %s\n" "TOTAL" "(${N_INCOMPLETE} sample(s) incomplete)" "${GRAND_FILES}/${GRAND_EXPECTED}" "${GRAND_PCT}" ""
