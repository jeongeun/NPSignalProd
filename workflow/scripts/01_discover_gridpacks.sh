#!/bin/bash
# ============================================================================
# 01_discover_gridpacks.sh
#
# Discover all Wprime M-${MASS} gridpacks available under ${GRIDPACK_DIR}
# and write a manifest TSV that every other script reads from.
#
# Usage:
#   ./01_discover_gridpacks.sh
#
# Env overrides:
#   GRIDPACK_DIR=/some/other/path  MASS=6400  ./01_discover_gridpacks.sh
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

if [ ! -d "${GRIDPACK_DIR}" ]; then
  echo "ERROR: GRIDPACK_DIR does not exist: ${GRIDPACK_DIR}" >&2
  exit 1
fi

OUT_TSV="${MANIFEST_DIR}/gridpacks.tsv"
backup_if_exists "${OUT_TSV}"

log "Scanning ${GRIDPACK_DIR} for Wprime M-${MASS} gridpacks ..."

{
  printf 'process\tmass\tkR\tsample_tag\tgridpack_path\n'
  find "${GRIDPACK_DIR}" -maxdepth 1 -type f \
       \( -name "WprimeToENu_M-${MASS}_kR-*.tar.xz" -o -name "WprimeToMuNu_M-${MASS}_kR-*.tar.xz" \) \
       | sort \
       | while read -r f; do
           tag="$(sample_tag_from_gridpack "${f}")"
           proc="$(process_from_sample_tag "${tag}")"
           kr="$(kr_from_sample_tag "${tag}")"
           mass="$(mass_from_sample_tag "${tag}")"
           # Store the physical (symlink-resolved) path: this cluster's
           # /u/user/<you>/scratch is a symlink onto a second NFS export
           # that the el8 production container cannot see, so any path
           # crossing it fails inside the container at gridpack-read time.
           fphys="$(readlink -f "${f}")"
           printf '%s\t%s\t%s\t%s\t%s\n' "${proc}" "${mass}" "${kr}" "${tag}" "${fphys}"
         done
} > "${OUT_TSV}"

n=$(( $(wc -l < "${OUT_TSV}") - 1 ))
log "Found ${n} gridpack(s). Manifest written to ${OUT_TSV}"
echo
echo "----------------------------------------------------------------------"
column -t -s$'\t' "${OUT_TSV}"
echo "----------------------------------------------------------------------"

if [ "${n}" -eq 0 ]; then
  echo "WARNING: no gridpacks matched WprimeTo{E,Mu}Nu_M-${MASS}_kR-*.tar.xz" >&2
  exit 1
fi

# Sanity: warn (do not fail) if a process is missing some kR values the
# other process has -- this is informational only, since gridpacks may not
# be symmetric between ENu and MuNu at discovery time.
enu_krs=$(awk -F'\t' '$1=="WprimeToENu"{print $3}' "${OUT_TSV}" | sort -u)
mnu_krs=$(awk -F'\t' '$1=="WprimeToMuNu"{print $3}' "${OUT_TSV}" | sort -u)
if [ "${enu_krs}" != "${mnu_krs}" ]; then
  echo "NOTE: kR values differ between WprimeToENu and WprimeToMuNu gridpacks:" >&2
  echo "  WprimeToENu  kR: $(echo ${enu_krs} | tr '\n' ' ')" >&2
  echo "  WprimeToMuNu kR: $(echo ${mnu_krs} | tr '\n' ' ')" >&2
fi
