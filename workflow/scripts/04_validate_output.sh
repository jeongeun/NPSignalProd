#!/bin/bash
# ============================================================================
# 04_validate_output.sh <path/to/nanoAODSIM.root> [--deep]
#
# Fast check (always): file exists and is non-empty, and a matching
# ".info.txt" sidecar (written at production time) is reported if present.
#
# Deep check (--deep or DEEP_CHECK=1): additionally spins up a throwaway
# CMSSW environment inside the el8 container (matching the era encoded in
# the filename) and runs edmFileUtil -e / edmDumpEventContent directly on
# the file. Slower (~10-30s), meant for spot-checks, not for scanning
# thousands of files.
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

FILE="${1:?usage: 04_validate_output.sh <file.root> [--deep]}"
DEEP="${DEEP_CHECK:-0}"
[ "${2:-}" = "--deep" ] && DEEP=1

echo "---- validating: ${FILE} ----"

if [ ! -e "${FILE}" ]; then
  echo "FAIL: file does not exist"
  exit 1
fi
# Resolve to the physical (symlink-free) path -- see the README's "Known
# environment quirk" section: /u/user/<you>/scratch aliases a second NFS
# export that the el8 container cannot see by that name.
FILE="$(readlink -f "${FILE}")"

SIZE=$(stat -c%s "${FILE}" 2>/dev/null || stat -f%z "${FILE}")
if [ "${SIZE}" -le 0 ]; then
  echo "FAIL: file is empty (0 bytes)"
  exit 1
fi
echo "OK: file exists, size=${SIZE} bytes"

if [ -f "${FILE}.info.txt" ]; then
  echo "-- production info sidecar --"
  cat "${FILE}.info.txt"
fi

if [ "${DEEP}" != "1" ]; then
  echo "PASS (fast check only; re-run with --deep for edmFileUtil / edmDumpEventContent)"
  exit 0
fi

# ---- deep check -------------------------------------------------------
require_cvmfs

BASE="$(basename "${FILE}")"
# Expect: nanoAODSIM_<ERA>_<sample_tag...>_job####_nev####_seed####.root
ERA_GUESS="$(echo "${BASE}" | sed -E 's/^nanoAODSIM_([^_]+(preEE|postEE)?|2023)_.*/\1/')"
if ! printf '%s\n' "${ERAS[@]}" | grep -qx "${ERA_GUESS}"; then
  echo "WARNING: could not confidently parse era from filename '${BASE}', trying each known era."
fi

TMP_DEEP="$(mktemp -d "${TEST_DIR}/deepcheck.XXXXXX")"
TMP_DEEP="$(readlink -f "${TMP_DEEP}")"
trap 'rm -rf "${TMP_DEEP}"' EXIT
FILE_DIR_PHYS="$(dirname "${FILE}")"

run_deep_for_era() {
  local era="$1"
  set_era_params "${era}"
  local inner="${TMP_DEEP}/deep_inner.sh"
  cat > "${inner}" <<EOF
#!/bin/bash
set -euo pipefail
cd "${TMP_DEEP}"
export SCRAM_ARCH=${ARCH_STEP4}
source /cvmfs/cms.cern.ch/cmsset_default.sh
[ -d ${REL_STEP4}/src ] || scram p CMSSW ${REL_STEP4}
cd ${REL_STEP4}/src
eval \`scram runtime -sh\`
echo "-- edmFileUtil -e --"
edmFileUtil -e "file:${FILE}"
echo "-- edmDumpEventContent (first 40 lines) --"
edmDumpEventContent "file:${FILE}" | head -40
EOF
  "${CMSSW_EL8_HELPER}" -B "${TMP_DEEP}" -B "${FILE_DIR_PHYS}" --command-to-run "bash" < "${inner}"
}

if printf '%s\n' "${ERAS[@]}" | grep -qx "${ERA_GUESS}"; then
  run_deep_for_era "${ERA_GUESS}"
else
  ok=0
  for era in "${ERAS[@]}"; do
    if run_deep_for_era "${era}" 2>/dev/null; then ok=1; break; fi
  done
  [ "${ok}" -eq 1 ] || { echo "FAIL: deep check could not determine a working era/release for this file"; exit 1; }
fi

echo "PASS (deep check)"
