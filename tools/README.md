# Building A4LEARN from csv files <a href="https://www.a4studydata.org/"><img src="../man/figures/logo.png" align="right" height="138" /></a>

To generate the package from source csv files:

- clone this repository
- download A4 and LEARN clinical data from either <https://www.a4studydata.org/> or <https://www.synapse.org/a4_learn_datasharing> and
  copy all directories to [data-raw](data-raw)
- `source('data-raw/data-prep.R', chdir=TRUE)` to convert
  `data-raw/*.csv` files to `data/*.rda` files
- `source('tools/build.R', chdir=TRUE)` to generate documentation and
  build R package

## Supplemental extracts

The public download is missing Roche plasma pTau217, Roche results for
~1,935 screening samples (mostly AB40/AB42) outside the A1040 transfer, and LEARN PET scan
dates (all tau scans; amyloid follow-up scans). These are added from internal sources (all git-ignored):

- `data-raw/Clinical/`: the public download
- `data-raw/a4learn_unblinded_roster.csv`: RID / SCRNO / SCRNO_LEARN / BID linkage
- `data-raw/roche/`: raw Roche transfers and sample manifests
- internal `A4` and `LEARN` R packages (visit dates, `taumeta`, Invicro SUVR)

Steps:

1. `source('data-raw/supplemental-prep.R', chdir=TRUE)` writes de-identified
   extracts (BID + day offsets) to `data-raw/supplemental/` and aggregate
   checks to `supplemental-prep-log.txt`. Day offsets use each participant's
   consent/T0 anchors recovered from internal visit dates and public `SV`.
2. `source('data-raw/data-prep.R', chdir=TRUE)` builds `data/*.rda` from
   `data-raw/Clinical/` and merges the extracts:
   - `biomarker_Plasma_Roche_supplement.csv` rows are appended to
     `biomarker_Plasma_Roche_Results`: `TPP217` for all samples, plus results
     from the cumulative `A4_datafile1-3` transfers (latest delivery wins) for
     samples not in A1040. Lab comments (sample not received, contamination)
     are carried in `LABRESC` with `LABRESN` set to missing.
   - `imaging_SUVR_LEARN_dates.csv` fills missing LEARN scan dates in
     `imaging_SUVR_amyloid` (follow-up scans) and `imaging_SUVR_tau`
     without overwriting.

If either extract is absent, `data-prep.R` warns and builds without it.

### SAMPLE_IDs for added samples

New `SAMPLE_ID`s (currently Roche `TPP217`) are the first 32 hex characters of
HMAC-SHA256(salt, accession number). Two internal artifacts make them
reproducible; both live in git-ignored `data-raw/supplemental/` and must be
archived to a restricted internal location (not the repo, not public Box):

- **Salt** (secret): looked up from env var `A4LEARN_SAMPLE_SALT`, then macOS
  Keychain item `A4LEARN_SAMPLE_SALT`, then `.sample_id_salt`. A new salt is
  only generated on a first run with no crosswalk; if a crosswalk exists and no
  salt is found, `supplemental-prep.R` stops.
- **Crosswalk** `sample_id_crosswalk.csv` (accession -> BID -> SAMPLE_ID):
  the durable record of issued IDs. Existing entries are always reused, and the
  script stops if the current salt does not reproduce them.

Future Roche transfers: add rows with the same `sample_id()` helper and a new
`SOURCE` label so earlier IDs never change.

## Reagent lot

`LBRLOT` (Reagent Lot Number) is a sponsor-defined LB variable following CDISC
naming (<= 8 characters, `LB` prefix). It is populated for `TPP217` only; the
raw A1040 transfer has no lot for the other Roche tests. In a formal SDTM
submission it would be carried in `SUPPLB` (`QNAM = "LBRLOT"`).
