#!/bin/bash
# ============================================================================
# 00_config.sh
#
# Central configuration for the Wprime -> e/mu + nu Run3 NanoAOD production
# workflow. This file is *sourced* by every other script, never run directly.
#
# All era-specific cmsDriver.py options below were extracted verbatim from
# the authoritative McM "get test" scripts already present in this area:
#
#   2022preEE  : step1_EXO-Run3Summer22wmLHEGS-00563_test.sh
#                step2_EXO-Run3Summer22DRPremix-00423_test.sh
#                step3_EXO-Run3Summer22MiniAODv4-00068_test.sh
#                step4_EXO-Run3Summer22NanoAODv12-00068_test.sh
#   2022postEE : step1_EXO-Run3Summer22EEwmLHEGS-00577_test.sh
#                step2_EXO-Run3Summer22EEDRPremix-00433_test.sh
#                step3_EXO-Run3Summer22EEMiniAODv4-00073_test.sh
#                stpe4_EXO-Run3Summer22EENanoAODv12-00073_test.sh   (note: "stpe4" typo in filename)
#   2023       : step1_EXO-Run3Summer23wmLHEGS-00204_test.sh
#                step2_EXO-Run3Summer23DRPremix-01194_test.sh
#                step3_EXO-Run3Summer23MiniAODv4-01194_test.sh
#                step4_EXO-Run3Summer23NanoAODv12-00718_test.sh
#
# No physics option (era/conditions/step/geometry/beamspot/procModifiers/
# eventcontent/datatier) was invented here; only job-specific parts were
# adapted: input gridpack path, --number/--number_out, random seed,
# --python_filename, --fileout/--filein chaining, and working directory.
#
# EXCEPTION: step4 (NANO)'s McM "get test" script literally reads
# `--eventcontent NANOEDMAODSIM`. That value is correct only for the McM
# validation job / the per-job "Production" task in an official multi-job
# WMAgent request, where the *un-flattened* (EDM-wrapped nanoaod::FlatTable)
# output of many small jobs is later flattened+combined by a separate
# WMAgent-injected NanoAOD "Merge" task that itself runs with
# `--eventcontent NANOAODSIM` (CppType NanoAODOutputModule; see
# Configuration/Applications/python/ConfigBuilder.py, streamType handling
# around the "NANOAOD" in streamType check). This workflow has no merge
# task -- 03_run_chain.sh copies step4.root directly out as the final
# per-job deliverable -- so step4 in 03_run_chain.sh intentionally uses
# `--eventcontent NANOAODSIM` (NOT NANOEDMAODSIM) so each job's own output
# is already the final flat-branch NanoAODSIM format, matching the format
# of officially distributed NANOAODSIM datasets.
# ============================================================================

# ---- do not allow unset-variable / pipefail surprises in callers ----------
set -uo pipefail

# ---------------------------------------------------------------------------
# Top-level paths (all configurable via environment before sourcing)
# ---------------------------------------------------------------------------
: "${BASE_DIR:=/u/user/jelee/scratch/wp6p4tev_gen/MCprod}"
: "${NANOAOD_PROD_DIR:=${BASE_DIR}/nanoAODProd/Wp_M6p4TeV_13p6Prod}"
: "${WORKFLOW_DIR:=${NANOAOD_PROD_DIR}/workflow}"
: "${SCRIPT_DIR:=${WORKFLOW_DIR}/scripts}"
: "${TEMPLATE_DIR:=${WORKFLOW_DIR}/templates}"
: "${MANIFEST_DIR:=${WORKFLOW_DIR}/manifest}"
: "${CONDOR_DIR:=${WORKFLOW_DIR}/condor}"
: "${LOG_DIR:=${WORKFLOW_DIR}/logs}"
: "${TEST_DIR:=${WORKFLOW_DIR}/test}"
: "${OUTPUT_DIR:=${NANOAOD_PROD_DIR}/outputs}"
: "${BACKUP_DIR:=${WORKFLOW_DIR}/_backup}"

# Gridpack area (configurable). Default matches the area described by the user.
: "${GRIDPACK_DIR:=${BASE_DIR}/genproductions/bin/MadGraph5_aMCatNLO/gridpacks_Wprime_M6400_run3_el8}"

# Pre-resolved pileup (PREMIX) file lists, one LFN per line, fetched once via
# dasgoclient (see 00b_fetch_premix_lists.sh) instead of letting every single
# Condor job hit DAS itself. The PREMIX datasets here are huge (33507 files /
# ~719 TB for 2022, 37993 files for 2023) -- querying DAS live from inside
# each of 3000 per-job containers is both fragile (see HOME/.dasmaps fix in
# 03_run_chain.sh) and needlessly hammers the DAS server 3000x for an
# identical answer. cmsDriver.py's ConfigBuilder natively supports reading a
# local "filelist:<path>" instead of "dbs:<dataset>" (see filesFromList() in
# Configuration/Applications/python/ConfigBuilder.py) and bakes the resolved
# file list into the generated _cfg.py at config-build time, so this carries
# the same full pileup pool as the original dbs: query, just resolved once.
: "${PILEUP_LIST_2022:=${MANIFEST_DIR}/premix_2022_Summer22_124X_v11.list.txt}"
: "${PILEUP_LIST_2023:=${MANIFEST_DIR}/premix_2023_Summer23_130X_v13.list.txt}"

# Mass point to look for in gridpack filenames (configurable)
: "${MASS:=6400}"

# Processes and eras in scope
PROCESSES=(WprimeToENu WprimeToMuNu)
ERAS=(2022preEE 2022postEE 2023)

# ---------------------------------------------------------------------------
# Statistics / job-splitting knobs (all configurable via environment)
# ---------------------------------------------------------------------------
: "${TOTAL_EVENTS:=54000}"      # target events per sample per era
: "${EVENTS_PER_JOB:=900}"      # -> 54000/900 = 60 jobs/sample/era
: "${NTHREADS:=1}"              # cmsRun --nThreads/--nStreams (conservative default)
: "${KEEP_INTERMEDIATE:=0}"     # 1 = keep GEN-SIM/RAW/AOD/MiniAOD intermediates
: "${SCRAM_B_JOBS:=4}"

# Condor resource requests (configurable, tune after the local test)
: "${REQUEST_CPUS:=1}"
: "${REQUEST_MEMORY_MB:=4000}"
: "${REQUEST_DISK_KB:=10000000}"   # ~10 GB

# ---------------------------------------------------------------------------
# CMS environment helpers
# ---------------------------------------------------------------------------
CVMFS_CMS_ROOT="/cvmfs/cms.cern.ch"
CMSSW_EL8_HELPER="${CVMFS_CMS_ROOT}/common/cmssw-el8"

require_cvmfs() {
  if [ ! -d "${CVMFS_CMS_ROOT}" ]; then
    echo "ERROR: ${CVMFS_CMS_ROOT} is not available on this node. Aborting." >&2
    exit 1
  fi
  if [ ! -x "${CMSSW_EL8_HELPER}" ]; then
    echo "ERROR: ${CMSSW_EL8_HELPER} helper not found/executable. Aborting." >&2
    exit 1
  fi
}

require_proxy() {
  # A valid CMS VOMS proxy is required for the DRPremix step (remote pileup
  # dataset read over xrootd). We only *check*, we never try to create one
  # non-interactively (that would require a passphrase).
  local proxy="${X509_USER_PROXY:-/tmp/x509up_u$(id -u)}"
  if ! voms-proxy-info --file "${proxy}" --exists --valid 1:00 >/dev/null 2>&1; then
    echo "ERROR: no valid CMS VOMS proxy with >=1h left found at ${proxy}." >&2
    echo "       Run:  voms-proxy-init --voms cms --valid 192:00" >&2
    exit 1
  fi
  export X509_USER_PROXY="${proxy}"
}

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

mkdirs_base() {
  mkdir -p "${WORKFLOW_DIR}" "${TEMPLATE_DIR}" "${MANIFEST_DIR}" "${CONDOR_DIR}" \
           "${LOG_DIR}" "${TEST_DIR}" "${OUTPUT_DIR}" "${BACKUP_DIR}"
}

# backup_if_exists <path> : move an existing file/dir into BACKUP_DIR with a
# timestamp suffix instead of silently overwriting it. Never deletes data.
backup_if_exists() {
  local target="$1"
  if [ -e "${target}" ]; then
    mkdir -p "${BACKUP_DIR}"
    local ts base dst
    ts="$(date '+%Y%m%d_%H%M%S')"
    base="$(basename "${target}")"
    dst="${BACKUP_DIR}/${base}.bak_${ts}"
    log "Backing up existing '${target}' -> '${dst}'"
    mv "${target}" "${dst}"
  fi
}

# ---------------------------------------------------------------------------
# Per-era cmsDriver.py parameter table (authoritative, extracted from the
# reference step scripts listed above).
#
# Sets the following globals:
#   REL_STEP1/2/3/4, ARCH_STEP1/2/3/4   CMSSW release + SCRAM_ARCH per step
#   GT1 (step1,2)  GT2 (step3,4)         global tags
#   ERA1 (step1,2,4)  ERA3 (step3)       --era flag
#   BEAMSPOT                             step1 --beamspot
#   HLTMENU                              step2a HLT menu suffix
#   PROC_MOD_2A / PROC_MOD_2B             --procModifiers (2B may be empty)
#   PILEUP_INPUT                         step2a --pileup_input dataset
# ---------------------------------------------------------------------------
set_era_params() {
  local era="$1"
  case "${era}" in
    2022preEE)
      REL_STEP1=CMSSW_12_4_11_patch3 ; ARCH_STEP1=el8_amd64_gcc10
      REL_STEP2=CMSSW_12_4_11_patch3 ; ARCH_STEP2=el8_amd64_gcc10
      REL_STEP3=CMSSW_13_0_13        ; ARCH_STEP3=el8_amd64_gcc11
      REL_STEP4=CMSSW_13_0_13        ; ARCH_STEP4=el8_amd64_gcc11
      GT1=124X_mcRun3_2022_realistic_v12
      GT2=130X_mcRun3_2022_realistic_v5
      ERA1=Run3
      ERA3="Run3,run3_miniAOD_12X"
      BEAMSPOT=Realistic25ns13p6TeVEarly2022Collision
      HLTMENU=2022v12
      PROC_MOD_2A="premix_stage2,siPixelQualityRawToDigi"
      PROC_MOD_2B="siPixelQualityRawToDigi"
      PILEUP_INPUT="filelist:${PILEUP_LIST_2022}"
      ;;
    2022postEE)
      REL_STEP1=CMSSW_12_4_11_patch3 ; ARCH_STEP1=el8_amd64_gcc10
      REL_STEP2=CMSSW_12_4_11_patch3 ; ARCH_STEP2=el8_amd64_gcc10
      REL_STEP3=CMSSW_13_0_13        ; ARCH_STEP3=el8_amd64_gcc11
      REL_STEP4=CMSSW_13_0_13        ; ARCH_STEP4=el8_amd64_gcc11
      GT1=124X_mcRun3_2022_realistic_postEE_v1
      GT2=130X_mcRun3_2022_realistic_postEE_v6
      ERA1=Run3
      ERA3="Run3,run3_miniAOD_12X"
      BEAMSPOT=Realistic25ns13p6TeVEarly2022Collision
      HLTMENU=2022v14
      PROC_MOD_2A="premix_stage2,siPixelQualityRawToDigi"
      PROC_MOD_2B="siPixelQualityRawToDigi"
      PILEUP_INPUT="filelist:${PILEUP_LIST_2022}"
      ;;
    2023)
      REL_STEP1=CMSSW_13_0_17 ; ARCH_STEP1=el8_amd64_gcc11
      REL_STEP2=CMSSW_13_0_14 ; ARCH_STEP2=el8_amd64_gcc11
      REL_STEP3=CMSSW_13_0_14 ; ARCH_STEP3=el8_amd64_gcc11
      REL_STEP4=CMSSW_13_0_14 ; ARCH_STEP4=el8_amd64_gcc11
      GT1=130X_mcRun3_2023_realistic_v15
      GT2=130X_mcRun3_2023_realistic_v15
      ERA1=Run3_2023
      ERA3=Run3_2023
      BEAMSPOT=Realistic25ns13p6TeVEarly2023Collision
      HLTMENU=2023v12
      PROC_MOD_2A="premix_stage2"
      PROC_MOD_2B=""
      PILEUP_INPUT="filelist:${PILEUP_LIST_2023}"
      ;;
    *)
      echo "ERROR: unknown era '${era}'. Known eras: ${ERAS[*]}" >&2
      exit 1
      ;;
  esac
}

# sample_tag_from_gridpack <path> -> prints e.g.
#   WprimeToENu_M-6400_kR-1p0_LO_NNPDF31nnlo
sample_tag_from_gridpack() {
  local f
  f="$(basename "$1")"
  echo "${f}" | sed -E 's/_[A-Za-z0-9]+_amd64_gcc[0-9]+_CMSSW_.*\.tar\.xz$//'
}

process_from_sample_tag() {
  echo "$1" | sed -E 's/^(WprimeToENu|WprimeToMuNu)_.*/\1/'
}

kr_from_sample_tag() {
  echo "$1" | sed -E 's/.*_kR-([^_]+)_.*/\1/'
}

mass_from_sample_tag() {
  echo "$1" | sed -E 's/.*_M-([0-9]+)_.*/\1/'
}

# ---------------------------------------------------------------------------
# compute_seed <era> <sample_tag> <jobidx> <kind> [attempt]
#
# Deterministic, collision-free RandomNumberGeneratorService seed.
#
# Uniqueness is guaranteed BY CONSTRUCTION (mixed-radix bit-packing of known,
# bounded-range indices), not by hashing: every distinct
# (mass, kR, process, era, jobidx, kind, attempt) tuple maps to a distinct
# integer, so there is no birthday-bound collision risk the way there was
# with the old `cksum(era_tag) % 100000 + idx` scheme (which never even
# encoded "kind", so e.g. a validation run and a same-jobidx production job
# could in principle land on the same seed).
#
#   kind    : validation | pilot | production | retry   (required)
#   attempt : retry generation, 0 = first try (default 0; only matters for
#             retry, since 10_resubmit_failed.sh reruns the SAME jobidx and
#             must not reuse the seed of the failed attempt)
#
# Bit layout (LSB->MSB), all indices 0-based, total ~24 bits so the result
# stays far below both the 2^31-1 signed-int ceiling and the ~9-digit range
# conventionally recommended for CMSSW seeds:
#   jobidx    10 bits (0-1023)   -- Condor job index within a sample/era
#   mass_idx   2 bits (0-3)      -- position in KNOWN_MASSES
#   kr_idx     3 bits (0-7)      -- position in KNOWN_KRS
#   proc_idx   1 bit  (0-1)      -- position in PROCESSES
#   era_idx    2 bits (0-3)      -- position in ERAS
#   kind_idx   2 bits (0-3)      -- validation/pilot/production/retry
#   attempt    4 bits (0-15)     -- retry generation
# ---------------------------------------------------------------------------
KNOWN_MASSES=(6400)
KNOWN_KRS=(0p01 0p1 1p0 2p0 3p0 5p0)
JOB_KINDS=(validation pilot production retry)

_index_of() {
  # _index_of <needle> <haystack...> -> prints 0-based index, or exits 1
  local needle="$1"; shift
  local i=0
  for x in "$@"; do
    if [ "${x}" = "${needle}" ]; then echo "${i}"; return 0; fi
    i=$((i+1))
  done
  return 1
}

compute_seed() {
  local era="$1" tag="$2" idx="$3" kind="$4" attempt="${5:-0}"
  local proc kr mass era_idx proc_idx kr_idx mass_idx kind_idx

  proc="$(process_from_sample_tag "${tag}")"
  kr="$(kr_from_sample_tag "${tag}")"
  mass="$(mass_from_sample_tag "${tag}")"

  era_idx="$(_index_of "${era}" "${ERAS[@]}")" \
    || { echo "ERROR: compute_seed: unknown era '${era}' (not in ERAS)" >&2; exit 1; }
  proc_idx="$(_index_of "${proc}" "${PROCESSES[@]}")" \
    || { echo "ERROR: compute_seed: unknown process '${proc}' derived from sample_tag '${tag}'" >&2; exit 1; }
  kr_idx="$(_index_of "${kr}" "${KNOWN_KRS[@]}")" \
    || { echo "ERROR: compute_seed: unknown kR '${kr}' derived from sample_tag '${tag}' (add it to KNOWN_KRS in 00_config.sh)" >&2; exit 1; }
  mass_idx="$(_index_of "${mass}" "${KNOWN_MASSES[@]}")" \
    || { echo "ERROR: compute_seed: unknown mass '${mass}' derived from sample_tag '${tag}' (add it to KNOWN_MASSES in 00_config.sh)" >&2; exit 1; }
  kind_idx="$(_index_of "${kind}" "${JOB_KINDS[@]}")" \
    || { echo "ERROR: compute_seed: unknown job kind '${kind}' (must be one of: ${JOB_KINDS[*]})" >&2; exit 1; }

  if [ "${idx}" -gt 1023 ] || [ "${idx}" -lt 0 ]; then
    echo "ERROR: compute_seed: jobidx ${idx} out of the supported 0-1023 range (widen the bit layout in 00_config.sh if you need more)" >&2
    exit 1
  fi
  if [ "${attempt}" -gt 15 ] || [ "${attempt}" -lt 0 ]; then
    echo "ERROR: compute_seed: attempt ${attempt} out of the supported 0-15 range" >&2
    exit 1
  fi

  echo $(( 1 \
    + idx \
    + mass_idx  * 1024 \
    + kr_idx    * 4096 \
    + proc_idx  * 32768 \
    + era_idx   * 65536 \
    + kind_idx  * 262144 \
    + attempt   * 1048576 ))
}

mkdirs_base
