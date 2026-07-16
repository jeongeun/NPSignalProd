#!/bin/bash
# ============================================================================
# 10_resubmit_failed.sh
#
# Scans the original joblist.txt and, for every job that either:
#   - has a .failed status marker, or
#   - has no .done marker AND no matching output root file, or
#   - has a .done marker but the output root file is actually missing
# writes a NEW joblist + submit file containing only those jobs, and prints
# the exact condor_submit command. Does NOT submit automatically.
# ============================================================================
set -euo pipefail
SCRIPT_DIR_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR_SELF}/00_config.sh"

JOBLIST="${CONDOR_DIR}/joblist.txt"
STATUS_DIR="${CONDOR_DIR}/status"
if [ ! -f "${JOBLIST}" ]; then
  echo "ERROR: ${JOBLIST} not found. Run 07_make_condor_submit.sh first." >&2
  exit 1
fi

TS="$(date '+%Y%m%d_%H%M%S')"
RESUB_JOBLIST="${CONDOR_DIR}/joblist_resubmit_${TS}.txt"
RESUB_SUBMIT="${CONDOR_DIR}/submit_resubmit_${TS}.condor"

: > "${RESUB_JOBLIST}"
NCHECKED=0; NNEED=0

while IFS=',' read -r era sample_tag process gridpack jobidx nevents jobkind attempt; do
  NCHECKED=$((NCHECKED+1))
  jobidx4=$(printf '%04d' "${jobidx}")
  jobtag="${era}_${sample_tag}_job${jobidx4}"
  done_marker="${STATUS_DIR}/${jobtag}.done"
  failed_marker="${STATUS_DIR}/${jobtag}.failed"
  out_glob="${OUTPUT_DIR}/${era}/${sample_tag}/nanoAODSIM_${era}_${sample_tag}_job${jobidx4}_"*.root

  need_resubmit=0
  if [ -f "${failed_marker}" ]; then
    need_resubmit=1
  elif [ ! -f "${done_marker}" ]; then
    # ls glob returns non-zero if nothing matches
    # shellcheck disable=SC2086
    if ! compgen -G "${out_glob}" >/dev/null 2>&1; then
      need_resubmit=1
    fi
  else
    # shellcheck disable=SC2086
    if ! compgen -G "${out_glob}" >/dev/null 2>&1; then
      need_resubmit=1
    fi
  fi

  if [ "${need_resubmit}" -eq 1 ]; then
    # Bump the attempt counter so compute_seed() (00_config.sh) gives this
    # retry a seed distinct from the failed attempt it replaces, instead of
    # silently regenerating the exact same events.
    next_attempt=$(( attempt + 1 ))
    echo "${era},${sample_tag},${process},${gridpack},${jobidx},${nevents},retry,${next_attempt}" >> "${RESUB_JOBLIST}"
    NNEED=$((NNEED+1))
    # clear stale markers so the new attempt is tracked cleanly
    rm -f "${done_marker}" "${failed_marker}"
  fi
done < "${JOBLIST}"

log "Checked ${NCHECKED} jobs; ${NNEED} need (re)submission."

if [ "${NNEED}" -eq 0 ]; then
  log "Nothing to resubmit."
  rm -f "${RESUB_JOBLIST}"
  exit 0
fi

cat > "${RESUB_SUBMIT}" <<EOF
# Auto-generated resubmission by 10_resubmit_failed.sh on $(date '+%Y-%m-%d %H:%M:%S')
universe                = vanilla
executable              = ${SCRIPT_DIR}/06_condor_wrapper.sh
arguments               = "\$(era) \$(sample_tag) \$(process) \$(gridpack) \$(jobidx) \$(nevents) \$(jobkind) \$(attempt)"

output                  = ${LOG_DIR}/\$(era)/\$(sample_tag)/job\$INT(jobidx,%04d).resubmit_${TS}.out
error                   = ${LOG_DIR}/\$(era)/\$(sample_tag)/job\$INT(jobidx,%04d).resubmit_${TS}.err
log                     = ${CONDOR_DIR}/log/condor_cluster_resubmit_${TS}.log

request_cpus            = ${REQUEST_CPUS}
request_memory          = ${REQUEST_MEMORY_MB}
request_disk            = ${REQUEST_DISK_KB}

should_transfer_files   = IF_NEEDED
when_to_transfer_output = ON_EXIT
getenv                  = False
use_x509userproxy       = True
x509userproxy           = ${X509_USER_PROXY:-/tmp/x509up_u$(id -u)}

queue era,sample_tag,process,gridpack,jobidx,nevents,jobkind,attempt from ${RESUB_JOBLIST}
EOF

log "Resubmit joblist : ${RESUB_JOBLIST} (${NNEED} jobs)"
log "Resubmit submit  : ${RESUB_SUBMIT}"
echo
echo "Review, then submit with:"
echo "  condor_submit ${RESUB_SUBMIT}"
