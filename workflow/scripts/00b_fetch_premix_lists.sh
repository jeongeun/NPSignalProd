#!/bin/bash
# ============================================================================
# 00b_fetch_premix_lists.sh
#
# Resolves the PREMIX pileup datasets (Neutrino_E-10_gun, one per era-group)
# to static LFN list files under manifest/, once, via dasgoclient. Every
# Condor job then reads the resulting file with cmsDriver's native
# "--pileup_input filelist:<path>" instead of "dbs:<dataset>", which avoids
# 3000 individual jobs each hitting DAS live (see 00_config.sh comments and
# the HOME/.dasmaps fix in 03_run_chain.sh for why that was fragile on this
# cluster's execute nodes to begin with).
#
# Re-run any time to refresh (e.g. if the PREMIX dataset gains new files);
# existing list files are backed up first via backup_if_exists().
#
# Usage:
#   ./00b_fetch_premix_lists.sh
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

require_cvmfs
require_proxy

fetch_one() {
  local dataset="$1" outfile="$2"
  backup_if_exists "${outfile}"
  log "Querying DAS for ${dataset} ..."
  local tmp="${outfile}.tmp"
  local dashome="${MANIFEST_DIR}/.dashome_fetch_$$"
  mkdir -p "${dashome}/.dasmaps"
  # Run inside the el8 container: dasgoclient lives there, and (per the
  # 03_run_chain.sh fix) needs a writable $HOME/.dasmaps to work at all.
  "${CMSSW_EL8_HELPER}" -B "${MANIFEST_DIR}" --command-to-run "bash" <<EOF
set -euo pipefail
export X509_USER_PROXY="${X509_USER_PROXY}"
export HOME="${dashome}"
dasgoclient --query="file dataset=${dataset}" > "${tmp}"
EOF
  local n
  n=$(wc -l < "${tmp}")
  if [ "${n}" -lt 1 ]; then
    echo "ERROR: DAS query for ${dataset} returned 0 files; not overwriting ${outfile}." >&2
    rm -f "${tmp}"
    rm -rf "${dashome}"
    exit 1
  fi
  mv "${tmp}" "${outfile}"
  rm -rf "${dashome}"
  log "Wrote ${n} files -> ${outfile}"
}

fetch_one "/Neutrino_E-10_gun/Run3Summer21PrePremix-Summer22_124X_mcRun3_2022_realistic_v11-v2/PREMIX" \
          "${PILEUP_LIST_2022}"

fetch_one "/Neutrino_E-10_gun/Run3Summer21PrePremix-Summer23_130X_mcRun3_2023_realistic_v13-v1/PREMIX" \
          "${PILEUP_LIST_2023}"

log "Done. 2022preEE/2022postEE and 2023 both read from these filelist: files (see PILEUP_INPUT in 00_config.sh)."
