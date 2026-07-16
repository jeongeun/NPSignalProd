# Wprime -> e/mu + nu (M-6400, Run3) NanoAODSIM production workflow

This directory contains a complete, self-contained workflow to turn the
MadGraph gridpacks in `gridpacks_Wprime_M6400_run3_el8/` into final
`NanoAODSIM.root` files for:

* Processes: `WprimeToENu`, `WprimeToMuNu`
* Mass: `M-6400`
* All `kR` values found in the gridpack area
* Eras: `2022preEE`, `2022postEE`, `2023`
* Target: 50,000 events per sample per era (configurable), split into many
  small Condor jobs (default: 500 events/job -> 100 jobs/sample/era)

**Nothing outside this `workflow/` directory was modified.** The existing
step scripts under `Ref_22preEE/`, `Ref_22postEE/`, `Ref_23/` and
`Configuration/GenProduction/python/` were only *read* as the authoritative
source of `cmsDriver.py` options; they are untouched. Any file this
workflow would otherwise overwrite is instead moved into `_backup/` with a
timestamp suffix (see `backup_if_exists()` in `00_config.sh`).

## Where the physics options come from

Every `cmsDriver.py` flag (era, conditions/global tag, `--step`, geometry,
beamspot, `--procModifiers`, eventcontent, datatier, HLT menu, pileup
dataset) is copied verbatim from the reference scripts and hardcoded, per
era, in `scripts/00_config.sh::set_era_params()`. The only things this
workflow adapts per job are exactly the parts the task asked for: the
gridpack path (inside the LHE fragment), `--number`/`--number_out`, the
random seed, `--python_filename`, the `--fileout`/`--filein` chaining
between steps, and the per-job working directory. If you ever change the
mass point or need a genuinely different physics configuration, edit that
one function; nothing else needs to change.

Note the well-known filename typo in the reference area is **not**
touched: `Ref_22postEE/stpe4_EXO-Run3Summer22EENanoAODv12-00073_test.sh`
(should be `step4_...`). This workflow's own step-4 script is correctly
named `06_condor_wrapper.sh` / `03_run_chain.sh` internally and doesn't
depend on that filename at all (the exact NanoAOD `cmsDriver.py` options
were still extracted from it).

## Directory layout

```
workflow/
  scripts/            all executable scripts (00_... through 11_...)
  templates/           generic LHE+Pythia8 fragment template
  manifest/            gridpacks.tsv (from discovery)
  condor/               joblist.txt, submit.condor, status/, log/
  logs/                per-job logs: logs/<era>/<sample_tag>/job####.log (+ .resource_usage.log, condor .out/.err)
  test/                 local-test scratch + outputs (kept separate from real production outputs)
  _backup/              anything this workflow would have overwritten, timestamped

outputs/<era>/<sample_tag>/   <- FINAL NanoAODSIM files land here (outside workflow/, per spec)
  nanoAODSIM_<era>_<sample_tag>_job####_nev<N>_seed<S>.root
  nanoAODSIM_..._....root.info.txt                (production metadata sidecar)
  nanoAODSIM_..._....root.edmDumpEventContent.txt  (branch dump, best-effort)
```

## Prerequisites (checked automatically by the scripts)

* `/cvmfs/cms.cern.ch` must be mounted (`require_cvmfs`, everything aborts otherwise).
* A valid CMS VOMS proxy with the `cms` VO, e.g.:
  ```bash
  voms-proxy-init --voms cms --valid 192:00
  ```
  Scripts check `voms-proxy-info --exists --valid 1:00` and abort with a
  clear message if missing/expired (`require_proxy`). This is required
  because the DRPremix step reads a remote pileup dataset over xrootd.
* HTCondor client tools (`condor_submit`, `condor_q`) only needed at the
  Condor stage.

## Configuration (all in `scripts/00_config.sh`, override via environment)

| Variable            | Default                                                                                   | Meaning |
|---------------------|--------------------------------------------------------------------------------------------|---------|
| `GRIDPACK_DIR`       | `.../MadGraph5_aMCatNLO/gridpacks_Wprime_M6400_run3_el8`                                    | where to look for gridpacks |
| `MASS`               | `6400`                                                                                      | mass point to match in filenames |
| `TOTAL_EVENTS`       | `54000`                                                                                     | target events per sample per era |
| `EVENTS_PER_JOB`     | `900`                                                                                       | events per Condor job (-> 100 jobs/sample/era by default) |
| `NTHREADS`           | `1`                                                                                         | `cmsRun --nThreads/--nStreams` (raise after checking the local test's memory/CPU) |
| `KEEP_INTERMEDIATE`  | `0`                                                                                          | `1` = keep GEN-SIM/RAW/AOD/MiniAOD intermediates instead of deleting after success |
| `REQUEST_CPUS`       | `1`                                                                                          | Condor `request_cpus` |
| `REQUEST_MEMORY_MB`  | `4000`                                                                                       | Condor `request_memory` (tune from the local test's `resource_usage.log`) |
| `REQUEST_DISK_KB`    | `10000000` (~10GB)                                                                           | Condor `request_disk` |

## Step-by-step usage

### 0) One-time: make everything executable (already done, kept for completeness)
```bash
chmod +x /u/user/jelee/scratch/wp6p4tev_gen/MCprod/nanoAODProd/Wp_M6p4TeV_13p6Prod/workflow/scripts/*.sh
```

### 1) Discover available gridpacks
```bash
cd /u/user/jelee/scratch/wp6p4tev_gen/MCprod/nanoAODProd/Wp_M6p4TeV_13p6Prod/workflow/scripts
./01_discover_gridpacks.sh
```
Writes `../manifest/gridpacks.tsv` (process, mass, kR, sample_tag, gridpack_path)
and prints a table. Safe to re-run any time (backs up the old manifest first).

### 2) Run ONE small local test (before touching Condor)
```bash
TEST_ERA=2022preEE TEST_PROCESS=WprimeToMuNu TEST_KR=0p01 TEST_NEVENTS=20 \
  nohup ./05_local_test.sh > ../test/local_test_$(date +%Y%m%d_%H%M%S).log 2>&1 &
disown
tail -f ../test/local_test_*.log      # Ctrl-C to stop following; the job keeps running
```
This runs the *entire* chain (wmLHEGS -> DRPremix -> MiniAOD -> NanoAOD) for
one sample/era with a small event count, in its own scratch directory under
`../test/scratch/`, and leaves the intermediates in place (the local test
forces `KEEP_INTERMEDIATE=1`) so you can inspect every `_cfg.py` and
intermediate `.root` file. Expect this to take from several minutes to
~30-60 minutes depending mostly on the DRPremix RECO step and cvmfs/NFS
load, since a fresh CMSSW release area is set up per release and 4 real
`cmsRun` steps execute.

At the end it automatically runs `04_validate_output.sh --deep` on the
produced file (existence + size + `edmFileUtil -e` + a partial
`edmDumpEventContent`), and prints a per-step wall-time / peak-RSS summary
from `resource_usage.log`.

**Do not proceed to Condor submission until this prints `LOCAL TEST PASSED.`**

Repeat for at least one more (era, process) combination if you want extra
confidence, e.g. `TEST_ERA=2023 TEST_PROCESS=WprimeToENu TEST_KR=1p0`.

### 3) Tune resources from the test's numbers
Look at `../test/scratch/<jobtag>/resource_usage.log` (or the copy at
`../logs/<era>/<sample_tag>/job0000.resource_usage.log`):
```
RESOURCE step1_cmsRun wall_s=... peak_rss_kB=... rc=0
RESOURCE step2a_cmsRun wall_s=... peak_rss_kB=... rc=0
RESOURCE step2b_cmsRun wall_s=... peak_rss_kB=... rc=0
RESOURCE step3_cmsRun wall_s=... peak_rss_kB=... rc=0
RESOURCE step4_cmsRun wall_s=... peak_rss_kB=... rc=0
```
Scale `peak_rss_kB` up a bit (headroom) and set `REQUEST_MEMORY_MB`
accordingly; scale total wall time by `EVENTS_PER_JOB / TEST_NEVENTS` to
estimate real job length before picking `EVENTS_PER_JOB`.

**Actual numbers from a verified 20-event local test** (2022preEE,
WprimeToMuNu kR-0.01, `NTHREADS=1`, this cluster, 2026-07-11), for
reference:
```
RESOURCE step1_cmsRun wall_s=857  peak_rss_kB=1264500  rc=0   (wmLHEGS: LHE,GEN,SIM)
RESOURCE step2a_cmsRun wall_s=600 peak_rss_kB=2965220  rc=0   (DRPremix: DIGI,DATAMIX,L1,DIGI2RAW,HLT)
RESOURCE step2b_cmsRun wall_s=280 peak_rss_kB=2499016  rc=0   (DRPremix: RAW2DIGI,L1Reco,RECO,RECOSIM)
RESOURCE step3_cmsRun wall_s=248  peak_rss_kB=1926812  rc=0   (MiniAOD: PAT)
RESOURCE step4_cmsRun wall_s=96   peak_rss_kB=1522592  rc=0   (NanoAOD: NANO)
```
Peak memory across all steps was ~2.97 GB (step2a), comfortably under the
default `REQUEST_MEMORY_MB=4000`. Total wall time was ~37 minutes for only
20 events, and a large fraction of step1/step2a's time is **fixed
overhead** (CMSSW release setup, cvmfs cold reads, PDF/geometry init, LO
matrix-element setup) rather than per-event cost -- so do **not** assume
linear scaling to `EVENTS_PER_JOB=500` (that would overestimate ~25x).
Before committing to the full production, it is worth running one more
local test at a larger `TEST_NEVENTS` (e.g. 100-200) to get a better
per-event slope estimate for step1/step2a specifically, then picking
`EVENTS_PER_JOB` so a single job comfortably fits within your Condor
queue's wall-time limit.

### 4) Generate (but do not submit) the full Condor job set
```bash
TOTAL_EVENTS=50000 EVENTS_PER_JOB=500 REQUEST_MEMORY_MB=4000 \
  ./07_make_condor_submit.sh
```
Writes `../condor/joblist.txt` (one line per job: era,sample_tag,process,
gridpack,jobidx,nevents) and `../condor/submit.condor`. Review before
submitting:
```bash
wc -l ../condor/joblist.txt
head ../condor/joblist.txt
condor_submit -dry-run /dev/stdout ../condor/submit.condor | head -60
```

### 5) Submit the full production (explicit, separate step)
```bash
./08_submit_condor.sh          # asks for interactive "yes" confirmation
# or, non-interactively once you are sure:
./08_submit_condor.sh --yes
```

### 6) Monitor
```bash
./09_monitor.sh                 # one-shot report: condor_q, done/failed counts, output counts
watch -n 60 ./09_monitor.sh      # keep refreshing
# or leave it running unattended over ssh disconnects:
nohup bash -c 'while true; do ./09_monitor.sh >> ../logs/monitor.log; sleep 300; done' &
disown
```
Useful raw commands it wraps:
```bash
condor_q $USER
condor_q $USER -af JobStatus | sort | uniq -c
find ../condor/status -name '*.failed'
find ../outputs -name '*.root' | wc -l
tail -f ../logs/<era>/<sample_tag>/job0001.log
```

### 7) Resubmit failed / missing jobs
```bash
./10_resubmit_failed.sh
# prints e.g.:
#   Resubmit joblist : ../condor/joblist_resubmit_20260101_120000.txt (7 jobs)
#   Resubmit submit  : ../condor/submit_resubmit_20260101_120000.condor
condor_submit ../condor/submit_resubmit_20260101_120000.condor
```
A job is considered failed/missing if it has a `.failed` status marker, or
has no `.done` marker and no matching output file, or (rare) a `.done`
marker but the output file is actually absent. Re-run this after every
monitoring pass until `Nothing to resubmit.` is printed.

### 8) Final summary
```bash
./11_summary.sh            # fast: sums the nevNNNN token from filenames
DEEP=1 ./11_summary.sh     # sums nevents_actual from each .info.txt sidecar instead
```
Prints a per-era/per-sample table of file counts and total events produced,
plus a grand total, so you can confirm 50,000 events/sample/era were
reached (or see exactly which combinations are short).

## Manual spot-check of any single output file
```bash
./04_validate_output.sh /path/to/nanoAODSIM_....root            # fast: exists + size + .info.txt
./04_validate_output.sh /path/to/nanoAODSIM_....root --deep      # + edmFileUtil -e + edmDumpEventContent
```

## Notes on scratch / cleanup behaviour

* Each job runs in its own scratch directory: the Condor-provided
  `$_CONDOR_SCRATCH_DIR` if available, else `/tmp/$USER/wprime_scratch/<jobtag>`.
* On success, only the final NanoAODSIM file (+ small text sidecars) is
  copied to `outputs/<era>/<sample_tag>/`; the scratch dir (CMSSW release
  areas, GEN-SIM/RAW/AOD/MiniAOD intermediates, `_cfg.py` files) is deleted
  unless `KEEP_INTERMEDIATE=1`.
* On failure, the scratch dir is deliberately **kept** (regardless of
  `KEEP_INTERMEDIATE`) so you can debug; clean it up by hand once done:
  `rm -rf /tmp/$USER/wprime_scratch/<jobtag>` or the path printed in the log.
* Logs always go to `logs/<era>/<sample_tag>/job####.log` (independent of
  scratch cleanup) plus Condor's own `.condor.out`/`.condor.err` next to it.

## Known environment quirk (already handled)

On this cluster, `/u/user/<you>/scratch` is a **symlink** to
`/d0/scratch/<you>`, and these two paths are served by two *different* NFS
servers/exports (`mount` shows `/u/user` from one host and `/d0` from a
different one). The `el8` Apptainer/Singularity container started by the
`cmssw-el8` helper only has `/d0` reachable when it happens to be
auto-bound (Apptainer auto-binds the invoking process's home directory and
current working directory); it does **not** generically mount `/d0`. Any
path that has to cross the `/u/user/.../scratch` symlink therefore fails
*inside the container* (reproducibly, not intermittently) with errors like
`mkdir: cannot create directory '/u/user/jelee/scratch': File exists` --
even though the exact same path works fine on the host, where both
filesystems are mounted directly. This was root-caused by testing the
physical path (`/d0/scratch/...`) directly inside the container and
confirming it works immediately, every time, with no symlink involved.

The fix, applied in `03_run_chain.sh`:
* `WORKDIR` is resolved to its physical, symlink-free form with
  `readlink -f` before use, and the script `cd`s into its (already
  existing) physical parent directory before invoking the container, so
  Apptainer's automatic cwd-bind captures the correct, reachable mount.
* The inner per-job script and the LHE fragment are never referenced by
  path *inside* the container at all -- the inner script is piped in via
  stdin (`cmssw-el8 --command-to-run "bash" < script.sh`) and the fragment
  content is embedded directly inside it -- so the container never has to
  resolve a path on the host's home-area filesystem for either of them.

If you ever see a similar "No such file or directory" or "File exists"
error from inside a container step on this cluster, suspect exactly this:
some path in play still goes through `/u/user/<you>/scratch` instead of
the resolved `/d0/scratch/<you>` form.

## Re-running from scratch later

Everything above is idempotent and safe to re-run:
* `01_discover_gridpacks.sh` backs up the old manifest before writing a new one.
* `07_make_condor_submit.sh` backs up the old joblist/submit file before writing new ones.
* Re-running `05_local_test.sh` uses a fresh timestamped scratch directory each time.
* Re-running Condor generation with different `TOTAL_EVENTS`/`EVENTS_PER_JOB`
  simply produces a new job list; already-produced output files under
  `outputs/` are never deleted by any script here.
