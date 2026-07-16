#!/bin/bash
# ============================================================================
# 03_run_chain.sh
#
# Runs the full wmLHEGS -> DRPremix -> MiniAOD -> NanoAOD chain for ONE
# (era, sample, job index) and produces one final NanoAODSIM root file.
# Used both by 05_local_test.sh (one small local test) and by
# 06_condor_wrapper.sh (one Condor job).
#
# Required arguments:
#   --era ERA --sample-tag TAG --process PROC --gridpack PATH
#   --nevents N --jobidx IDX --workdir DIR
#   --jobkind {validation|pilot|production|retry}  (see compute_seed() in
#             00_config.sh -- part of the seed-uniqueness scheme, required)
# Optional:
#   --outdir DIR               (default: $OUTPUT_DIR)
#   --attempt N                 (default: 0; bump for each retry of the same
#                                jobidx so retries don't reuse a seed)
#   --keep-intermediate         (same effect as KEEP_INTERMEDIATE=1)
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

ERA="" ; SAMPLE_TAG="" ; PROCESS="" ; GRIDPACK_PATH="" ; NEVENTS="" ; JOBIDX="" ; WORKDIR=""
JOBKIND="" ; ATTEMPT="0"
OUTDIR="${OUTPUT_DIR}"

while [ $# -gt 0 ]; do
  case "$1" in
    --era) ERA="$2"; shift 2 ;;
    --sample-tag) SAMPLE_TAG="$2"; shift 2 ;;
    --process) PROCESS="$2"; shift 2 ;;
    --gridpack) GRIDPACK_PATH="$2"; shift 2 ;;
    --nevents) NEVENTS="$2"; shift 2 ;;
    --jobidx) JOBIDX="$2"; shift 2 ;;
    --workdir) WORKDIR="$2"; shift 2 ;;
    --outdir) OUTDIR="$2"; shift 2 ;;
    --jobkind) JOBKIND="$2"; shift 2 ;;
    --attempt) ATTEMPT="$2"; shift 2 ;;
    --keep-intermediate) KEEP_INTERMEDIATE=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

for v in ERA SAMPLE_TAG PROCESS GRIDPACK_PATH NEVENTS JOBIDX WORKDIR JOBKIND; do
  if [ -z "${!v}" ]; then
    echo "ERROR: missing required --${v,,} argument" >&2
    exit 2
  fi
done

require_cvmfs
require_proxy
set_era_params "${ERA}"

# Resolve the pileup "filelist:<path>" (see PILEUP_LIST_2022/2023 in
# 00_config.sh) to its physical, symlink-free path -- same /u/user -> /d0
# crossing issue as WORKDIR/GRIDPACK_PATH below, since it too must be
# readable by a plain `open()` inside the el8 container. The containing
# directory is bind-mounted alongside WORKDIR_PARENT/GRIDPACK_DIR_PHYS below.
PILEUP_LIST_DIR_PHYS=""
if [[ "${PILEUP_INPUT}" == filelist:* ]]; then
  PILEUP_LIST_PATH="${PILEUP_INPUT#filelist:}"
  if [ ! -f "${PILEUP_LIST_PATH}" ]; then
    echo "ERROR: pileup filelist not found: ${PILEUP_LIST_PATH}" >&2
    echo "       Run 00b_fetch_premix_lists.sh to (re)generate it." >&2
    exit 1
  fi
  PILEUP_LIST_PATH="$(readlink -f "${PILEUP_LIST_PATH}")"
  PILEUP_LIST_DIR_PHYS="$(dirname "${PILEUP_LIST_PATH}")"
  PILEUP_INPUT="filelist:${PILEUP_LIST_PATH}"
fi

if [ ! -f "${GRIDPACK_PATH}" ]; then
  echo "ERROR: gridpack not found: ${GRIDPACK_PATH}" >&2
  exit 1
fi
# Resolve to the physical path for the same reason WORKDIR is resolved
# below: the gridpack tarball is read by a plain `tar` inside the el8
# container (via ExternalLHEProducer's run script), which cannot cross the
# /u/user/<you>/scratch -> /d0/scratch/<you> symlink.
GRIDPACK_PATH="$(readlink -f "${GRIDPACK_PATH}")"

JOBIDX4=$(printf '%04d' "${JOBIDX}")
SEED=$(compute_seed "${ERA}" "${SAMPLE_TAG}" "${JOBIDX}" "${JOBKIND}" "${ATTEMPT}")
JOBTAG="${ERA}_${SAMPLE_TAG}_job${JOBIDX4}"

case "${WORKDIR}" in
  /*) : ;;
  *) echo "ERROR: --workdir must be an absolute path (got '${WORKDIR}')" >&2; exit 2 ;;
esac

# Resolve WORKDIR to its physical (symlink-free) path. On this cluster,
# /u/user/<you>/scratch is a symlink to a *different* NFS mount
# (/d0/scratch/<you>, served by a different server) that is not visible
# inside the el8 container. mkdir/cd on the symlinked form reproducibly
# fails inside the container ("File exists", from mkdir hitting the dangling
# symlink entry itself); the plain physical path works. `readlink -f`
# resolves this even for a not-yet-created leaf directory.
#
# Resolving the path alone is not sufficient, though: Apptainer's automatic
# bind of the invoking process's cwd only covers *that one* directory tree.
# WORKDIR and GRIDPACK_PATH are generally in two unrelated trees (production
# area vs. gridpack area), so both are passed to the container as explicit
# `-B` bind mounts below (see step 3) rather than relying on cwd-auto-bind
# to happen to cover both.
WORKDIR="$(readlink -f "${WORKDIR}")"
WORKDIR_PARENT="$(dirname "${WORKDIR}")"
mkdir -p "${WORKDIR_PARENT}"
cd "${WORKDIR_PARENT}"
GRIDPACK_DIR_PHYS="$(dirname "${GRIDPACK_PATH}")"

JOB_LOG_DIR="${LOG_DIR}/${ERA}/${SAMPLE_TAG}"
mkdir -p "${JOB_LOG_DIR}"
LOGFILE="${JOB_LOG_DIR}/job${JOBIDX4}.log"

log "=== ${JOBTAG} ===" | tee -a "${LOGFILE}" >&2
log "workdir=${WORKDIR} nevents=${NEVENTS} seed=${SEED} gridpack=${GRIDPACK_PATH}" | tee -a "${LOGFILE}" >&2

# ---------------------------------------------------------------------------
# 1) Generate the per-job LHE fragment.
#
# IMPORTANT: this is written under the *stable, already-existing* JOB_LOG_DIR,
# never under WORKDIR itself. WORKDIR is a brand-new per-job directory that
# only the container (see step 2 below) ever creates; a directory just
# created by the host process was observed to be briefly invisible through
# the container's own (independent) mount of the same NFS export. Writing
# host-only artifacts (fragment, inner script) to a stable directory that
# both this host process reads and writes itself avoids that race entirely.
# ---------------------------------------------------------------------------
FRAGMENT_TMP="${JOB_LOG_DIR}/job${JOBIDX4}.fragment.py"
"${SCRIPT_DIR}/02_make_fragment.sh" "${GRIDPACK_PATH}" "${NEVENTS}" "${FRAGMENT_TMP}" >> "${LOGFILE}" 2>&1
FRAGMENT_BASENAME="${SAMPLE_TAG}-fragment.py"

# ---------------------------------------------------------------------------
# 2) Generate the inner script that will run *inside* the el8 container
#    (from the quoted template further below, with placeholders substituted).
#    It is piped into the container via stdin (see step 3), and its very
#    first action is to mkdir+cd into WORKDIR itself -- so WORKDIR is always
#    created by the same process (the container) that immediately uses it,
#    with no cross-client visibility gap.
# ---------------------------------------------------------------------------
INNER="${JOB_LOG_DIR}/job${JOBIDX4}.run_inner.sh"

cat > "${INNER}" <<'INNER_TEMPLATE_EOF'
#!/bin/bash
set -euo pipefail
WORKDIR="__WORKDIR__"
mkdir -p "${WORKDIR}"
cd "${WORKDIR}"
# Inside the el8 container HOME defaults to /srv, which is root-owned and
# not writable by this user on this cluster's execute nodes. dasgoclient
# (invoked internally to resolve the "dbs:..." pileup dataset for step2a)
# needs to write its map cache to $HOME/.dasmaps; when it can't, the DAS
# query silently fails ("DAS failed 3 times- I give up", found files: []),
# which then fails PreMixingModule with NoSecondaryFiles. Point HOME at the
# writable per-job scratch dir instead, for every step in this container run.
export HOME="${WORKDIR}"
mkdir -p "${HOME}/.dasmaps"
RESOURCE_LOG="${WORKDIR}/resource_usage.log"
: > "${RESOURCE_LOG}"

CURRENT_STEP="init"
trap 'echo "FATAL: run_inner.sh failed during ${CURRENT_STEP}" >&2' ERR

# Measures wall time and peak RSS (via /proc, no external "time" binary needed)
run_and_measure() {
  local label="$1"; shift
  local start end peak=0 pid rss rc
  start=$(date +%s)
  "$@" &
  pid=$!
  while kill -0 "${pid}" 2>/dev/null; do
    if [ -r "/proc/${pid}/status" ]; then
      rss=$(awk '/VmHWM/{print $2}' "/proc/${pid}/status" 2>/dev/null || true)
      if [ -n "${rss:-}" ] && [ "${rss}" -gt "${peak}" ] 2>/dev/null; then peak=${rss}; fi
    fi
    sleep 2
  done
  wait "${pid}"
  rc=$?
  end=$(date +%s)
  echo "RESOURCE ${label} wall_s=$((end-start)) peak_rss_kB=${peak} rc=${rc}" >> "${RESOURCE_LOG}"
  return "${rc}"
}

setup_release() {
  local rel="$1" arch="$2"
  export SCRAM_ARCH="${arch}"
  source /cvmfs/cms.cern.ch/cmsset_default.sh
  cd "${WORKDIR}"
  if [ ! -d "${rel}/src" ]; then
    scram p CMSSW "${rel}"
  fi
}

CURRENT_STEP="step1 (wmLHEGS)"
echo "=== ${CURRENT_STEP} ==="
(
  setup_release "__REL_STEP1__" "__ARCH_STEP1__"
  cd "__REL_STEP1__/src"
  eval `scram runtime -sh`
  mkdir -p Configuration/GenProduction/python
  cat > "Configuration/GenProduction/python/__FRAGMENT_BASENAME__" <<'FRAGMENT_EOF'
###FRAGMENT_CONTENT_HERE###
FRAGMENT_EOF
  scram b -j __SCRAM_B_JOBS__
  cmsDriver.py "Configuration/GenProduction/python/__FRAGMENT_BASENAME__" \
    --eventcontent RAWSIM,LHE \
    --customise Configuration/DataProcessing/Utils.addMonitoring \
    --datatier GEN-SIM,LHE \
    --conditions __GT1__ \
    --beamspot __BEAMSPOT__ \
    --customise_commands process.RandomNumberGeneratorService.externalLHEProducer.initialSeed="int(__SEED__)" \
    --step LHE,GEN,SIM \
    --geometry DB:Extended \
    --era __ERA1__ \
    --python_filename "${WORKDIR}/step1_cfg.py" \
    --fileout "file:${WORKDIR}/step1.root" \
    --number __NEVENTS__ --number_out __NEVENTS__ \
    --nThreads __NTHREADS__ --nStreams __NTHREADS__ \
    --no_exec --mc
  run_and_measure step1_cmsRun cmsRun "${WORKDIR}/step1_cfg.py"
)
echo "=== ${CURRENT_STEP} OK ==="

CURRENT_STEP="step2a (DRPremix: DIGI-DATAMIX-L1-DIGI2RAW-HLT)"
echo "=== ${CURRENT_STEP} ==="
(
  setup_release "__REL_STEP2__" "__ARCH_STEP2__"
  cd "__REL_STEP2__/src"
  eval `scram runtime -sh`
  cmsDriver.py \
    --eventcontent PREMIXRAW \
    --customise Configuration/DataProcessing/Utils.addMonitoring \
    --datatier GEN-SIM-RAW \
    --conditions __GT1__ \
    --step DIGI,DATAMIX,L1,DIGI2RAW,HLT:__HLTMENU__ \
    --procModifiers __PROC_MOD_2A__ \
    --geometry DB:Extended \
    --datamix PreMix \
    --era __ERA1__ \
    --python_filename "${WORKDIR}/step2a_cfg.py" \
    --fileout "file:${WORKDIR}/step2_0.root" \
    --filein "file:${WORKDIR}/step1.root" \
    --number __NEVENTS__ --number_out __NEVENTS__ \
    --pileup_input "__PILEUP_INPUT__" \
    --nThreads __NTHREADS__ --nStreams __NTHREADS__ \
    --no_exec --mc
  run_and_measure step2a_cmsRun cmsRun "${WORKDIR}/step2a_cfg.py"
)
echo "=== ${CURRENT_STEP} OK ==="

CURRENT_STEP="step2b (DRPremix: RAW2DIGI-L1Reco-RECO-RECOSIM)"
echo "=== ${CURRENT_STEP} ==="
(
  setup_release "__REL_STEP2__" "__ARCH_STEP2__"
  cd "__REL_STEP2__/src"
  eval `scram runtime -sh`
  cmsDriver.py \
    --eventcontent AODSIM \
    --customise Configuration/DataProcessing/Utils.addMonitoring \
    --datatier AODSIM \
    --conditions __GT1__ \
    --step RAW2DIGI,L1Reco,RECO,RECOSIM \
    __PROC_MOD_2B_FLAG__ \
    --geometry DB:Extended \
    --era __ERA1__ \
    --python_filename "${WORKDIR}/step2b_cfg.py" \
    --fileout "file:${WORKDIR}/step2.root" \
    --filein "file:${WORKDIR}/step2_0.root" \
    --number __NEVENTS__ --number_out __NEVENTS__ \
    --nThreads __NTHREADS__ --nStreams __NTHREADS__ \
    --no_exec --mc
  run_and_measure step2b_cmsRun cmsRun "${WORKDIR}/step2b_cfg.py"
)
echo "=== ${CURRENT_STEP} OK ==="

CURRENT_STEP="step3 (MiniAOD: PAT)"
echo "=== ${CURRENT_STEP} ==="
(
  setup_release "__REL_STEP3__" "__ARCH_STEP3__"
  cd "__REL_STEP3__/src"
  eval `scram runtime -sh`
  cmsDriver.py \
    --eventcontent MINIAODSIM \
    --customise Configuration/DataProcessing/Utils.addMonitoring \
    --datatier MINIAODSIM \
    --conditions __GT2__ \
    --step PAT \
    --geometry DB:Extended \
    --era __ERA3__ \
    --python_filename "${WORKDIR}/step3_cfg.py" \
    --fileout "file:${WORKDIR}/step3.root" \
    --filein "file:${WORKDIR}/step2.root" \
    --number __NEVENTS__ --number_out __NEVENTS__ \
    --nThreads __NTHREADS__ --nStreams __NTHREADS__ \
    --no_exec --mc
  run_and_measure step3_cmsRun cmsRun "${WORKDIR}/step3_cfg.py"
)
echo "=== ${CURRENT_STEP} OK ==="

CURRENT_STEP="step4 (NanoAOD: NANO)"
echo "=== ${CURRENT_STEP} ==="
(
  setup_release "__REL_STEP4__" "__ARCH_STEP4__"
  cd "__REL_STEP4__/src"
  eval `scram runtime -sh`
  cmsDriver.py \
    --scenario pp \
    --era __ERA1__ \
    --customise Configuration/DataProcessing/Utils.addMonitoring \
    --step NANO \
    --conditions __GT2__ \
    --datatier NANOAODSIM \
    --eventcontent NANOAODSIM \
    --python_filename "${WORKDIR}/step4_cfg.py" \
    --fileout "file:${WORKDIR}/step4.root" \
    --filein "file:${WORKDIR}/step3.root" \
    --number __NEVENTS__ --number_out __NEVENTS__ \
    --nThreads __NTHREADS__ --nStreams __NTHREADS__ \
    --no_exec --mc
  run_and_measure step4_cmsRun cmsRun "${WORKDIR}/step4_cfg.py"
  { edmFileUtil -e "file:${WORKDIR}/step4.root" || true ; } > "${WORKDIR}/step4_edmFileUtil.txt" 2>&1
  # edmFileUtil -e prints "... (R runs, L lumis, N events, B bytes)"; pull N
  # specifically out of that line. The previous `grep -oE '[0-9]+' | tail -1`
  # instead grabbed the LAST digit run anywhere in the file, which is almost
  # always a stray digit from unrelated boilerplate further down (e.g. the
  # "...release 1_8_0 or later" FileIndex warning) rather than the actual
  # event count -- it was silently wrong for every job in this production.
  NEVT="$(sed -nE 's/.*\(([0-9]+) runs?, ([0-9]+) lumis?, ([0-9]+) events?,.*/\3/p' "${WORKDIR}/step4_edmFileUtil.txt" | tail -1)"
  echo "${NEVT:-UNKNOWN}" > "${WORKDIR}/step4_nevents.txt"
  { edmDumpEventContent "file:${WORKDIR}/step4.root" || true ; } > "${WORKDIR}/step4_edmDumpEventContent.txt" 2>&1
)
echo "=== ${CURRENT_STEP} OK ==="

touch "${WORKDIR}/CHAIN_SUCCESS"
echo "CHAIN_OK"
INNER_TEMPLATE_EOF

PROC_MOD_2B_FLAG=""
if [ -n "${PROC_MOD_2B}" ]; then
  PROC_MOD_2B_FLAG="--procModifiers ${PROC_MOD_2B}"
fi

sed -i \
  -e "s#__WORKDIR__#${WORKDIR}#g" \
  -e "s#__FRAGMENT_BASENAME__#${FRAGMENT_BASENAME}#g" \
  -e "s#__NEVENTS__#${NEVENTS}#g" \
  -e "s#__SEED__#${SEED}#g" \
  -e "s#__NTHREADS__#${NTHREADS}#g" \
  -e "s#__SCRAM_B_JOBS__#${SCRAM_B_JOBS}#g" \
  -e "s#__REL_STEP1__#${REL_STEP1}#g" -e "s#__ARCH_STEP1__#${ARCH_STEP1}#g" \
  -e "s#__REL_STEP2__#${REL_STEP2}#g" -e "s#__ARCH_STEP2__#${ARCH_STEP2}#g" \
  -e "s#__REL_STEP3__#${REL_STEP3}#g" -e "s#__ARCH_STEP3__#${ARCH_STEP3}#g" \
  -e "s#__REL_STEP4__#${REL_STEP4}#g" -e "s#__ARCH_STEP4__#${ARCH_STEP4}#g" \
  -e "s#__GT1__#${GT1}#g" -e "s#__GT2__#${GT2}#g" \
  -e "s#__ERA1__#${ERA1}#g" -e "s#__ERA3__#${ERA3}#g" \
  -e "s#__BEAMSPOT__#${BEAMSPOT}#g" \
  -e "s#__HLTMENU__#${HLTMENU}#g" \
  -e "s#__PROC_MOD_2A__#${PROC_MOD_2A}#g" \
  -e "s#__PROC_MOD_2B_FLAG__#${PROC_MOD_2B_FLAG}#g" \
  -e "s#__PILEUP_INPUT__#${PILEUP_INPUT}#g" \
  "${INNER}"

# Splice the actual LHE fragment content in at the marker line (sed's r/d
# idiom: queue the file's content for output right after the marker line,
# then delete the marker line itself). This embeds the fragment directly
# into the script piped via stdin, so the container never needs to read
# the fragment file by path either.
sed -i \
  -e "/###FRAGMENT_CONTENT_HERE###/r ${FRAGMENT_TMP}" \
  -e "/###FRAGMENT_CONTENT_HERE###/d" \
  "${INNER}"

# ---------------------------------------------------------------------------
# 3) Run the chain inside the el8 container (single container invocation
#    for all 4 steps; el8 hosts both gcc10 and gcc11 SCRAM_ARCH releases).
#
# The inner script is piped in via stdin ("bash" with no path argument)
# rather than referenced by path, and the LHE fragment content is embedded
# directly in it (previous step) rather than referenced by path either.
# Root cause this avoids: on this cluster, /u/user/<you>/scratch is a
# symlink onto a *second, separate* NFS export (/d0/...) that the el8
# container does not have mounted; any path lookup that has to cross that
# symlink fails inside the container even though it works fine on the host.
# WORKDIR itself is resolved to its physical (symlink-free) form above for
# the same reason, so the container only ever creates/uses paths on the one
# filesystem it actually has access to.
# ---------------------------------------------------------------------------
BIND_ARGS=(-B "${WORKDIR_PARENT}" -B "${GRIDPACK_DIR_PHYS}")
if [ -n "${PILEUP_LIST_DIR_PHYS}" ]; then
  BIND_ARGS+=(-B "${PILEUP_LIST_DIR_PHYS}")
fi

RC=0
log "Launching el8 container chain for ${JOBTAG} ..." | tee -a "${LOGFILE}" >&2
"${CMSSW_EL8_HELPER}" "${BIND_ARGS[@]}" \
  --command-to-run "bash" < "${INNER}" >> "${LOGFILE}" 2>&1 || RC=$?

if [ "${RC}" -ne 0 ] || [ ! -e "${WORKDIR}/CHAIN_SUCCESS" ]; then
  log "FAILED: ${JOBTAG} (rc=${RC}). Intermediate files kept at ${WORKDIR} for debugging." | tee -a "${LOGFILE}" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 4) Place the final NanoAODSIM output with the required naming convention
# ---------------------------------------------------------------------------
FINAL_DIR="${OUTDIR}/${ERA}/${SAMPLE_TAG}"
mkdir -p "${FINAL_DIR}"
FINAL_NAME="nanoAODSIM_${ERA}_${SAMPLE_TAG}_job${JOBIDX4}_nev${NEVENTS}_seed${SEED}.root"
FINAL_PATH="${FINAL_DIR}/${FINAL_NAME}"

cp -f "${WORKDIR}/step4.root" "${FINAL_PATH}"

NEVT_ACTUAL="UNKNOWN"
[ -f "${WORKDIR}/step4_nevents.txt" ] && NEVT_ACTUAL="$(cat "${WORKDIR}/step4_nevents.txt")"

cat > "${FINAL_PATH}.info.txt" <<EOF
era=${ERA}
process=${PROCESS}
sample_tag=${SAMPLE_TAG}
gridpack_path=${GRIDPACK_PATH}
jobidx=${JOBIDX}
jobkind=${JOBKIND}
attempt=${ATTEMPT}
nevents_requested=${NEVENTS}
nevents_actual=${NEVT_ACTUAL}
seed=${SEED}
host=$(hostname)
produced=$(date '+%Y-%m-%d %H:%M:%S')
workdir=${WORKDIR}
EOF

[ -f "${WORKDIR}/step4_edmDumpEventContent.txt" ] && cp -f "${WORKDIR}/step4_edmDumpEventContent.txt" "${FINAL_PATH}.edmDumpEventContent.txt"
[ -f "${WORKDIR}/resource_usage.log" ] && cp -f "${WORKDIR}/resource_usage.log" "${JOB_LOG_DIR}/job${JOBIDX4}.resource_usage.log"

log "SUCCESS: ${JOBTAG} -> ${FINAL_PATH} (nevents_actual=${NEVT_ACTUAL})" | tee -a "${LOGFILE}" >&2

# ---------------------------------------------------------------------------
# 5) Clean intermediate files unless explicitly asked to keep them
# ---------------------------------------------------------------------------
if [ "${KEEP_INTERMEDIATE}" != "1" ]; then
  log "Cleaning intermediate scratch dir ${WORKDIR} (KEEP_INTERMEDIATE=0)" | tee -a "${LOGFILE}" >&2
  rm -rf "${WORKDIR}"
else
  log "KEEP_INTERMEDIATE=1: leaving ${WORKDIR} in place" | tee -a "${LOGFILE}" >&2
fi

echo "${FINAL_PATH}"
