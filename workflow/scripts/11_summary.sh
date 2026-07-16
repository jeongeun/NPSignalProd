#!/bin/bash
# ============================================================================
# 11_summary.sh
#
# Counts produced NanoAODSIM files and estimates total events produced per
# sample per era, by parsing the "_nevNNNN_" token embedded in each output
# filename (fast; no ROOT/CMSSW needed). Each job's requested event count
# was already verified at production time via edmFileUtil (see the .info.txt
# sidecar next to each file, which also stores nevents_actual).
#
# Add DEEP=1 to instead sum nevents_actual from the .info.txt sidecars
# (falls back to the filename token if a sidecar is missing).
# ============================================================================
set -uo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

: "${DEEP:=0}"

printf "%-12s %-55s %8s %12s %12s\n" "ERA" "SAMPLE" "FILES" "EVENTS" "TARGET"
echo "--------------------------------------------------------------------------------------------------"

GRAND_FILES=0
GRAND_EVENTS=0

for era in "${ERAS[@]}"; do
  [ -d "${OUTPUT_DIR}/${era}" ] || continue
  for sdir in "${OUTPUT_DIR}/${era}"/*/; do
    [ -d "${sdir}" ] || continue
    sample="$(basename "${sdir}")"
    nfiles=0
    nevents_sum=0
    while IFS= read -r -d '' f; do
      nfiles=$((nfiles+1))
      if [ "${DEEP}" = "1" ] && [ -f "${f}.info.txt" ]; then
        nact=$(awk -F= '/^nevents_actual=/{print $2}' "${f}.info.txt")
        if [[ "${nact}" =~ ^[0-9]+$ ]]; then
          nevents_sum=$((nevents_sum + nact))
          continue
        fi
      fi
      base="$(basename "${f}")"
      nev=$(echo "${base}" | sed -E 's/.*_nev([0-9]+)_seed.*/\1/')
      [[ "${nev}" =~ ^[0-9]+$ ]] && nevents_sum=$((nevents_sum + nev))
    done < <(find "${sdir}" -maxdepth 1 -name '*.root' -print0)

    printf "%-12s %-55s %8d %12d %12d\n" "${era}" "${sample}" "${nfiles}" "${nevents_sum}" "${TOTAL_EVENTS}"
    GRAND_FILES=$((GRAND_FILES+nfiles))
    GRAND_EVENTS=$((GRAND_EVENTS+nevents_sum))
  done
done

echo "--------------------------------------------------------------------------------------------------"
printf "%-12s %-55s %8d %12d\n" "TOTAL" "" "${GRAND_FILES}" "${GRAND_EVENTS}"
echo
echo "(DEEP=1 ./11_summary.sh sums nevents_actual from .info.txt sidecars instead of trusting filenames)"
