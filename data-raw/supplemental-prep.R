# Build supplemental extracts missing from the public A4/LEARN download ----
#
# INTERNAL: requires unblinded roster, raw Roche files, and the internal A4 and
# LEARN R packages. Outputs de-identified CSVs (BID + day offsets only) to
# data-raw/supplemental/, which data-prep.R merges into the public datasets.
#
#   source('data-raw/supplemental-prep.R', chdir = TRUE)
#
# Outputs:
#   supplemental/biomarker_Plasma_Roche_supplement.csv  (pTau217 + missing samples)
#   supplemental/imaging_SUVR_LEARN_dates.csv   (amyloid + tau)
#   supplemental/sample_id_crosswalk.csv    (INTERNAL: accession -> SAMPLE_ID)
#   supplemental/supplemental-prep-log.txt   (aggregate checks only)

library(tidyverse); library(readxl)

supp_dir <- "supplemental"
dir.create(supp_dir, showWarnings = FALSE)
log_file <- file.path(supp_dir, "supplemental-prep-log.txt")
cat("supplemental-prep.R run", format(Sys.time()), "\n", file = log_file)
log_line <- function(...) cat(..., "\n", file = log_file, append = TRUE)
# counts for the log, masking small cells (< 10)
tab_masked <- function(x) { t <- table(x)
  paste(names(t), ifelse(t < 10, "<10", t), collapse = " ") }

get_pkg_data <- function(pkg, object, file = object) {
  e <- new.env(); data(list = file, package = pkg, envir = e); get(object, e)
}
# strip haven labels (LEARN EDC dates are 'labelled') and return a plain Date
as_plain_date <- function(x) {
  is_date <- inherits(x, "Date")
  x <- unclass(x); attributes(x) <- NULL
  if (is_date) structure(as.numeric(x), class = "Date") else as.Date(as.character(x))
}
read_chr <- function(f)read_csv(f, col_types = cols(.default = "c"), show_col_types = FALSE)

# ID linkage ----
roster <- read_chr("a4learn_unblinded_roster.csv")  # RID, SCRNO_LEARN, SCRNO, BID
stopifnot(!anyDuplicated(roster$RID), !anyDuplicated(roster$BID))

# Consent / T0 anchors ----
# The public *_DAYS_CONSENT and *_DAYS_T0 are (date - anchor). Recover each
# participant's anchors from internal visit dates (A4::SV, which covers A4,
# LEARN and SF) and the public SV day offsets.
public_sv <- read_csv(file.path("Clinical", "Derived Data", "SV.csv"),
  show_col_types = FALSE, guess_max = Inf)
internal_sv <- get_pkg_data("A4", "SV", "DERIVED_SV") %>%
  mutate(RID = as.character(RID)) %>%
  left_join(roster %>% select(RID, BID), by = "RID") %>%
  transmute(BID, VISITCD, SVDATE = as.Date(substr(SVSTDTC, 1, 10)))
anchors <- public_sv %>%
  inner_join(internal_sv, by = c("BID", "VISITCD")) %>%
  filter(!is.na(SVDATE), !is.na(SVSTDTC_DAYS_CONSENT)) %>%
  mutate(
    consent = as.numeric(SVDATE) - SVSTDTC_DAYS_CONSENT,
    t0 = as.numeric(SVDATE) - SVSTDTC_DAYS_T0) %>%
  group_by(BID, SUBSTUDY) %>%
  summarise(
    n_consent = n_distinct(consent),
    n_t0 = n_distinct(t0[!is.na(t0)]),
    consent = median(consent),
    t0 = median(t0, na.rm = TRUE),
    .groups = "drop") %>%
  mutate(t0 = if_else(is.nan(t0), NA_real_, t0))
log_line("Anchors: participants =", nrow(anchors),
  "| constant consent anchor =", mean(anchors$n_consent == 1),
  "| constant T0 anchor =", mean(anchors$n_t0 <= 1))
stopifnot("Inconsistent consent anchors" = mean(anchors$n_consent == 1) > 0.99)
anchors <- anchors %>% select(BID, SUBSTUDY, consent, t0)
to_days <- function(date, anchor) as.numeric(date) - anchor

# Roche plasma pTau217 ----
# RD003511 results keyed by original accession (OBARCODE); the sample manifest
# maps accession -> screening number (Patient #) -> BID via the roster.
manifest <- read_excel(
  file.path("roche", "Roche Sample Request", "A4 Roche Sample Manifest.xlsx"),
  col_types = "text") %>%
  select(ACCESSION = `Accession #`, SCRNO = `Patient #`) %>%
  distinct()
stopifnot(!anyDuplicated(manifest$ACCESSION))

ptau217_raw <- read_chr(file.path("roche", "RD003511_GRE_RD_TECH_PROD_20250227180845.csv"))
stopifnot(all(ptau217_raw$ASSAY == "pTau217"), !anyDuplicated(ptau217_raw$OBARCODE))

# Validate anchors against the public Roche file (same draws, raw dates in A1040)
a1040 <- read_chr(file.path("roche", "A1040_MCBG_EXL1_PROD_OPEN_20211214123000.csv")) %>%
  distinct(BID = PATNUM, LABD)
public_roche <- read_csv(file.path("Clinical", "External Data", "biomarker_Plasma_Roche_Results.csv"),
  show_col_types = FALSE, guess_max = Inf) %>%
  distinct(BID, LABD_DAYS_CONSENT, LABD_DAYS_T0)
chk <- a1040 %>% inner_join(anchors, by = "BID") %>%
  inner_join(public_roche, by = "BID", relationship = "many-to-many") %>%
  mutate(d = to_days(as.Date(LABD, "%Y%m%d"), consent))
log_line("Roche anchor validation vs public LABD_DAYS_CONSENT: exact match =",
  round(mean(chk$d == chk$LABD_DAYS_CONSENT, na.rm = TRUE), 4))

# De-identified SAMPLE_IDs ----
# SAMPLE_ID = first 32 hex chars of HMAC-SHA256(key = salt, accession). The salt
# is a secret: anyone holding it can re-derive IDs from accession numbers. Look-up
# order: env var A4LEARN_SAMPLE_SALT, macOS Keychain item "A4LEARN_SAMPLE_SALT",
# then data-raw/supplemental/.sample_id_salt. A new salt is generated only when
# none exists AND no crosswalk exists (first run).
# The crosswalk (accession -> BID -> SAMPLE_ID) is the durable record of issued
# IDs: IDs already in it are reused, so they stay stable even if the salt is lost.
salt_file <- file.path(supp_dir, ".sample_id_salt")
xwalk_file <- file.path(supp_dir, "sample_id_crosswalk.csv")
get_salt <- function() {
  s <- Sys.getenv("A4LEARN_SAMPLE_SALT")
  if (nzchar(s)) return(s)
  if (Sys.info()[["sysname"]] == "Darwin") {
    s <- suppressWarnings(tryCatch(system2("security",
      c("find-generic-password", "-s", "A4LEARN_SAMPLE_SALT", "-w"),
      stdout = TRUE, stderr = FALSE), error = function(e) character(0)))
    if (length(s) == 1 && nzchar(s) && is.null(attr(s, "status"))) return(s)
  }
  if (file.exists(salt_file)) return(readLines(salt_file, warn = FALSE)[1])
  if (file.exists(xwalk_file)) stop("Crosswalk exists but no salt found: restore ",
    "A4LEARN_SAMPLE_SALT (env/Keychain) or ", salt_file, " before generating new IDs.")
  s <- paste(sample(c(letters, LETTERS, 0:9), 48, replace = TRUE), collapse = "")
  writeLines(s, salt_file); Sys.chmod(salt_file, "600")
  message("Generated new SAMPLE_ID salt in ", salt_file, "; archive it securely.")
  s
}
salt <- get_salt()
hash_id <- function(x) substr(vapply(x, function(s)
  digest::hmac(salt, s, algo = "sha256"), character(1), USE.NAMES = FALSE), 1, 32)
xwalk_old <- if (file.exists(xwalk_file)) read_chr(xwalk_file) else
  tibble(SOURCE = character(), ACCESSION = character(), BID = character(), SAMPLE_ID = character())
# guard against a silently changed salt
if (nrow(xwalk_old)) stopifnot("Salt does not reproduce crosswalk SAMPLE_IDs" =
  all(hash_id(xwalk_old$ACCESSION) == xwalk_old$SAMPLE_ID))
sample_id <- function(acc) {
  ids <- xwalk_old$SAMPLE_ID[match(acc, xwalk_old$ACCESSION)]
  coalesce(ids, hash_id(acc))
}

roche_ptau217 <- ptau217_raw %>%
  left_join(manifest, by = c("OBARCODE" = "ACCESSION")) %>%
  left_join(roster %>% select(SCRNO, BID), by = "SCRNO") %>%
  left_join(anchors, by = "BID") %>%
  mutate(
    collection = as.Date(Collection_Date, "%d-%b-%Y"),
    blq = grepl("^<", RESULT),
    LABRESC = case_when(
      blq ~ "BLQ",
      COMREAS == "SAMPLE SHORT" ~ "QNS",
      !is.na(COMREAS) ~ COMREAS),
    LABRESN = if_else(blq, NA_real_, suppressWarnings(as.numeric(RESULT)))) %>%
  transmute(
    SUBSTUDY, BID,
    VISCODE = 1,
    LABNAM = "Roche Diagnostics",
    LABD_DAYS_CONSENT = to_days(collection, consent),
    LABD_DAYS_T0 = to_days(collection, t0),
    SAMPLE_ID = sample_id(OBARCODE),
    LBSPEC = "BLOOD",
    LBMETHOD = "ELECTROCHEMILUMINESCENCE IMMUNOASSAY",
    LBRLOT,
    LBTESTCD = "TPP217",
    LBMTDL = "Plasma pTau217",
    LABRESN,
    LABORESU = RESULTU,
    LABRESC) %>%
  arrange(SUBSTUDY, BID)

log_line("Roche pTau217: rows =", nrow(roche_ptau217),
  "| linked to BID =", mean(!is.na(roche_ptau217$BID)),
  "| with consent day =", mean(!is.na(roche_ptau217$LABD_DAYS_CONSENT)),
  "| BLQ =", sum(roche_ptau217$LABRESC %in% "BLQ"),
  "| other not-done =", sum(!is.na(roche_ptau217$LABRESC) & roche_ptau217$LABRESC != "BLQ"))
log_line("Roche pTau217 by SUBSTUDY:",
  paste(names(table(roche_ptau217$SUBSTUDY)), table(roche_ptau217$SUBSTUDY), collapse = " "))
stopifnot("Unlinked pTau217 samples" = all(!is.na(roche_ptau217$BID)))
log_line("Roche pTau217 reagent lots:",
  paste(names(table(roche_ptau217$LBRLOT, useNA = "ifany")),
    table(roche_ptau217$LBRLOT, useNA = "ifany"), collapse = " "))

# Roche screening markers for samples absent from the public file ----
# The public file derives from the A1040 transfer (2,353 samples). The MCBG
# A4_datafile1-3 transfers are cumulative re-deliveries covering ~4,289 samples;
# those not in A1040 (almost all AB40/AB42 only) are added here. The latest
# delivery wins where a result was revised.
datafiles <- sort(list.files("roche", "^A4_datafile.*\\.csv$", full.names = TRUE))
roche_df <- map_dfr(seq_along(datafiles), ~ read_chr(datafiles[.x]) %>% mutate(.delivery = .x)) %>%
  filter(!is.na(TESTCD)) %>%
  group_by(BARCODE, TESTCD) %>% slice_max(.delivery, n = 1, with_ties = FALSE) %>% ungroup()
a1040_samples <- unique(read_chr(file.path("roche",
  "A1040_MCBG_EXL1_PROD_OPEN_20211214123000.csv"))$ACCSNM)
result_codes <- c(BLQ = "BLQ", ALQ = "ALQ", QNS = "QNS")
roche_extra <- roche_df %>%
  filter(!BARCODE %in% a1040_samples) %>%
  left_join(manifest, by = c("BARCODE" = "ACCESSION")) %>%
  left_join(roster %>% select(SCRNO, BID), by = "SCRNO") %>%
  left_join(anchors, by = "BID")
log_line("Roche extra samples: samples =", n_distinct(roche_extra$BARCODE),
  "| unlinked to BID (dropped) =", n_distinct(roche_extra$BARCODE[is.na(roche_extra$BID)]))
roche_extra <- roche_extra %>%
  filter(!is.na(BID)) %>%
  mutate(
    collection = as.Date(COLLECTION_DATE, "%Y%m%d"),
    num = suppressWarnings(as.numeric(ORRES)),
    # lab comments (sample not received, contamination) invalidate the result
    LABRESC = case_when(
      !is.na(COMMENTS) ~ toupper(COMMENTS),
      ORRES %in% result_codes ~ ORRES,
      is.na(num) & !is.na(ORRES) ~ "NOT DONE"),
    LABRESN = if_else(is.na(LABRESC), num, NA_real_)) %>%
  transmute(
    SUBSTUDY, BID,
    VISCODE = 1,
    LABNAM = NAM,
    LABD_DAYS_CONSENT = to_days(collection, consent),
    LABD_DAYS_T0 = to_days(collection, t0),
    SAMPLE_ID = sample_id(BARCODE),
    LBSPEC = "BLOOD",
    LBMETHOD = "ELECTROCHEMILUMINESCENCE IMMUNOASSAY",
    LBRLOT = NA_character_,
    LBTESTCD = TESTCD,
    LBMTDL = TEST,
    LABRESN,
    LABORESU = ORRESU,
    LABRESC)
log_line("Roche extra rows by LBTESTCD:", tab_masked(roche_extra$LBTESTCD),
  "| by SUBSTUDY:", tab_masked(roche_extra$SUBSTUDY),
  "| result codes:", paste(names(table(roche_extra$LABRESC)), collapse = ", "),
  "| with consent day =", round(mean(!is.na(roche_extra$LABD_DAYS_CONSENT)), 4))

roche_supplement <- bind_rows(roche_ptau217, roche_extra) %>%
  arrange(SUBSTUDY, BID, LBTESTCD)
stopifnot(!anyDuplicated(roche_supplement[, c("SAMPLE_ID", "LBTESTCD")]))
write_csv(roche_supplement, file.path(supp_dir, "biomarker_Plasma_Roche_supplement.csv"), na = "")

# update crosswalk (internal only; contains accession numbers)
xwalk_new <- bind_rows(
  ptau217_raw %>% transmute(SOURCE = "RD003511", ACCESSION = OBARCODE),
  roche_df %>% filter(!BARCODE %in% a1040_samples) %>%
    distinct(ACCESSION = BARCODE) %>% mutate(SOURCE = "A4_datafile")) %>%
  left_join(manifest, by = "ACCESSION") %>%
  left_join(roster %>% select(SCRNO, BID), by = "SCRNO") %>%
  filter(!is.na(BID)) %>%
  transmute(SOURCE, ACCESSION, BID, SAMPLE_ID = sample_id(ACCESSION))
xwalk <- bind_rows(xwalk_old, xwalk_new) %>% distinct(ACCESSION, .keep_all = TRUE) %>%
  arrange(SOURCE, BID)
stopifnot(!anyDuplicated(xwalk$SAMPLE_ID))
write_csv(xwalk, xwalk_file, na = "")
Sys.chmod(xwalk_file, "600")
log_line("SAMPLE_ID crosswalk: entries =", nrow(xwalk),
  "| previously issued =", nrow(xwalk_old))

# LEARN PET scan dates (amyloid and tau) ----
# Public imaging_SUVR_amyloid (LEARN v066/v999) and imaging_SUVR_tau (all LEARN
# visits) lack scan dates. Primary source: Invicro SUVR scan_date (source of the
# public SUVR files); fallback: LEARN EDC PETDATE (petmeta = florbetapir,
# taumeta = flortaucipir).
invicro <- get_pkg_data("LEARN", "INVICRO_LEARN_SUVR") %>%
  distinct(SCRNO_LEARN = subject_id, visit_code, ligand, scan_date) %>%
  left_join(roster %>% select(SCRNO_LEARN, BID), by = "SCRNO_LEARN") %>%
  transmute(ligand, BID, VISCODE = as.numeric(sub("^v", "", visit_code)), scan_date)
edc <- bind_rows(
  get_pkg_data("LEARN", "petmeta") %>%
    transmute(ligand = "Florbetapir", RID, VISCODE, PETDATE = as_plain_date(PETDATE)),
  get_pkg_data("LEARN", "taumeta") %>%
    transmute(ligand = "Flortaucipir", RID, VISCODE, PETDATE = as_plain_date(PETDATE))) %>%
  mutate(RID = as.character(RID), VISCODE = as.numeric(VISCODE)) %>%
  left_join(roster %>% select(RID, BID), by = "RID") %>%
  filter(!is.na(PETDATE)) %>%
  # rare repeat entries: keep the latest record per scan
  group_by(ligand, BID, VISCODE) %>% slice_tail(n = 1) %>% ungroup()

stopifnot(!anyDuplicated(invicro[, c("ligand", "BID", "VISCODE")]))
pet_dates <- invicro %>%
  full_join(edc %>% select(ligand, BID, VISCODE, PETDATE),
    by = c("ligand", "BID", "VISCODE")) %>%
  mutate(date = coalesce(scan_date, PETDATE)) %>%
  filter(!is.na(BID), !is.na(date)) %>%
  left_join(anchors %>% select(BID, consent, t0), by = "BID") %>%
  transmute(ligand, BID, VISCODE,
    scan_date_DAYS_CONSENT = to_days(date, consent),
    scan_date_DAYS_T0 = to_days(date, t0))

for (lig in c("Florbetapir", "Flortaucipir")) {
  both <- invicro %>% filter(ligand == lig) %>%
    inner_join(edc %>% filter(ligand == lig), by = c("BID", "VISCODE"))
  log_line("LEARN", lig, "dates: scans =", sum(pet_dates$ligand == lig),
    "| Invicro vs EDC compared =", nrow(both),
    "| same date =", round(mean(both$scan_date == both$PETDATE, na.rm = TRUE), 3),
    "| within 7 days =", round(mean(abs(as.numeric(both$scan_date - both$PETDATE)) <= 7, na.rm = TRUE), 3))
}

write_csv(pet_dates, file.path(supp_dir, "imaging_SUVR_LEARN_dates.csv"), na = "")
message("Supplemental extracts written; see ", log_file)
