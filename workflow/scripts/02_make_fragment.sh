#!/bin/bash
# ============================================================================
# 02_make_fragment.sh <gridpack_path> <nevents> <out_fragment.py>
#
# Generates a per-job LHE+Pythia8 GEN fragment from the generic template,
# substituting only the gridpack tarball path and the number of LHE events
# to generate. The template itself is copied verbatim from the authoritative
# EXO-Run3Summer22wmLHEGS-00563-fragment.py (a generic_LHE_pythia8 fragment
# that is process/era-agnostic; all sample-specific physics comes from the
# gridpack tarball itself).
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

GRIDPACK_PATH="${1:?usage: 02_make_fragment.sh <gridpack_path> <nevents> <out_fragment.py>}"
NEVENTS="${2:?usage: 02_make_fragment.sh <gridpack_path> <nevents> <out_fragment.py>}"
OUT_FRAGMENT="${3:?usage: 02_make_fragment.sh <gridpack_path> <nevents> <out_fragment.py>}"

if [ ! -f "${GRIDPACK_PATH}" ]; then
  echo "ERROR: gridpack not found: ${GRIDPACK_PATH}" >&2
  exit 1
fi

TEMPLATE="${TEMPLATE_DIR}/generic_lhe_fragment_template.py"
if [ ! -f "${TEMPLATE}" ]; then
  echo "ERROR: fragment template not found: ${TEMPLATE}" >&2
  exit 1
fi

mkdir -p "$(dirname "${OUT_FRAGMENT}")"
sed -e "s#__GRIDPACK_PATH__#${GRIDPACK_PATH}#g" \
    -e "s#__NEVENTS__#${NEVENTS}#g" \
    "${TEMPLATE}" > "${OUT_FRAGMENT}"

echo "${OUT_FRAGMENT}"
