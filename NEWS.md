# A4LEARN 1.3.20261120

Built from the A4/LEARN data download of 2026-11-20. This release also adds
data that were missing from the public download, and fixes several build
issues.

## New data

### Roche Elecsys plasma pTau217

`biomarker_Plasma_Roche_Results` now includes Roche Elecsys plasma pTau217
(`LBTESTCD == "TPP217"`, `LBMTDL == "Plasma pTau217"`, pg/mL) for 4,287
screening samples: 923 A4, 487 LEARN and 2,877 screen-fail participants.

* Results below the limit of quantification have `LABRESC == "BLQ"` and a
  missing `LABRESN` (150 samples), following the convention already used in
  this file. Samples the lab could not measure have `LABRESC` set to `"QNS"`
  (quantity not sufficient) or `"INVALID RESULT"`.
* Collection timing is given as `LABD_DAYS_CONSENT` and `LABD_DAYS_T0`, like
  the other Roche tests.
* pTau217 is distinct from the Lilly P-tau217 assay in `biomarker_pTau217`.

### Reagent lot (`LBRLOT`)

New column `LBRLOT` (Reagent Lot Number) in `biomarker_Plasma_Roche_Results`.
It is populated for pTau217 only (lots `A01` and `DR02`); it is missing for the
other Roche tests because the source transfer did not report lots. We
recommend accounting for reagent lot when analyzing pTau217. `LBRLOT` follows
CDISC naming for a sponsor-defined lab variable (in an SDTM submission it
would be carried in `SUPPLB`).

### Additional Roche screening samples

Earlier releases included Roche results only for the 2,345 participants in
one Roche data transfer. Results for 1,935 additional screening samples, from
other transfers, are now included. These samples have results for
AB40 (`AMYLB40`) and AB42 (`AMYLB42`) only, apart from a handful with APOE4,
GFAP and NfL.

* Where a later transfer revised a result, the latest value is used.
* New result codes in `LABRESC`: `"ALQ"` (above limit of quantification) and
  `"SAMPLE NOT RECEIVED"`. Results flagged by the lab (for example, sample not
  received or contaminated) have the reason in `LABRESC` and a missing
  `LABRESN`.
* `SAMPLE_ID` is shared across tests from the same blood sample, so pTau217 and
  AB40/AB42 from one draw have the same `SAMPLE_ID`. One sample per participant
  is included; link to other datasets by `BID`.

### LEARN PET scan timing

LEARN scan timing (`scan_date_DAYS_CONSENT`, `scan_date_DAYS_T0`) was missing
from:

* `imaging_SUVR_tau`: all LEARN flortaucipir scans
* `imaging_SUVR_amyloid`: LEARN florbetapir follow-up scans (`VISCODE` 66 and
  999)

These are now filled in from the imaging core's scan records, with the study's
PET acquisition forms as a fallback. Every LEARN row in both datasets now has
scan timing. Existing values are not changed.

## Fixes

* Some values were silently set to missing on import because column types
  were guessed from the first 1,000 rows only. Affected columns:
  `biomarker_Plasma_Roche_Results$LABRESN`, `adlpqsp$AISUB4C` and
  `cssrs$ATTMPT5N`. Types are now guessed from the full file. Any
  non-numeric code in Roche `LABRESN` is moved to `LABRESC`.
* `%` in data dictionary text is now escaped, so it no longer truncates help
  pages.
* Methods and FAQ PDF vignettes are refreshed from the current download.
* `License` now points to a `LICENSE` file describing the A4/LEARN data use
  terms.

## Known issues

These gaps are in the public download and are tracked at
<https://github.com/atri-biostats/A4LEARN/issues>. They are also noted on the
affected help pages.

* **`imaging_Tau_PET_Stanford` and `imaging_Tau_PET_PetSurfer` visit and
  timing.** `VISCODE` is 2 for every record and does not match the tau PET
  visit codes in `imaging_SUVR_tau`, so the files cannot be joined to
  `imaging_SUVR_tau` by `BID` + `VISCODE`. Each participant has one scan, which
  appears to be the baseline tau PET (the earliest `imaging_SUVR_tau` scan,
  `VISCODE` 4 in A4 and 6 in LEARN), but this is not confirmed. Neither file
  has scan timing variables. `VISCODE` was missing from the data dictionary
  for these files and is now documented.
* **`clrm_ecg` test timing.** `TSTDTM_DAYS_CONSENT` and `TSTDTM_DAYS_T0` are
  missing for all records. Use `LBDTM_DAYS_CONSENT`/`LBDTM_DAYS_T0` for timing.

## Notes

* As in previous releases, no calendar dates are included. All timing
  variables are days relative to each participant's consent date
  (`*_DAYS_CONSENT`) or study start (`*_DAYS_T0`: A4 randomization or LEARN
  baseline). `*_DAYS_T0` is missing for screen failures.
* `data_download_date` is 2026-11-20.

# A4LEARN 1.2.20260114

* Built from the A4/LEARN data download of 2026-01-14.

# A4LEARN 1.1.20250808

* Built from the A4/LEARN data download of 2025-08-08.

# A4LEARN 1.0.20241030

* Initial release.
