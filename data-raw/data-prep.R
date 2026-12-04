library(tidyverse); library(devtools);

# Read in csv files ----
dir.create('../data')
data_download_date <- as.Date("2026-11-20")
usethis::use_data(data_download_date, overwrite = TRUE)
# Public download only. Other folders in data-raw/ (roster, roche/, supplemental/)
# hold internal files that must never become package datasets.
csv_files <- list.files("Clinical", pattern = "\\.csv$", full.names = TRUE, recursive = TRUE)
stopifnot("Duplicate csv names in Clinical/" = !anyDuplicated(basename(csv_files)))
for (file_name in csv_files) {
  df_name <- gsub("\\.csv$", "", basename(file_name))
  # guess_max = Inf: default type guessing (first 1000 rows) silently drops
  # later non-conforming values to NA (e.g. adlpqsp, cssrs, Roche LABRESN)
  df <- read_csv(file_name, guess_max = Inf, show_col_types = FALSE)
  if('VISCODE' %in% colnames(df)) df <- mutate(df, VISCODE = as.numeric(VISCODE))
  assign(df_name, df)
  # using defaults from usethis::use_data
  save(list = df_name, file = file.path("..", "data", paste0(df_name, ".rda")),
    compress = "bzip2", version = 2)
}

# Supplemental corrections ----
# The public download (as of data_download_date) is missing:
#   1. biomarker_Plasma_Roche_Results: Roche Elecsys plasma pTau217 (all
#      samples) and AB40/AB42 etc. for ~1,935 screening samples absent from
#      the A1040 transfer the public file was built from
#   2. LEARN PET scan dates: all imaging_SUVR_tau visits and
#      imaging_SUVR_amyloid follow-up (VISCODE 66, 999)
# Extracts in data-raw/supplemental/ are built by supplemental-prep.R
# (internal; see tools/README.md).
supp_dir <- "supplemental"

## Roche LABRESN type ----
# A few non-numeric codes in LABRESN make the column character under full type
# guessing (earlier builds silently set them to NA). Keep LABRESN numeric and
# carry any such code into LABRESC when that is empty.
if (is.character(biomarker_Plasma_Roche_Results$LABRESN)) {
  biomarker_Plasma_Roche_Results <- biomarker_Plasma_Roche_Results %>%
    mutate(
      .num = suppressWarnings(as.numeric(LABRESN)),
      .txt = if_else(!is.na(LABRESN) & is.na(.num), toupper(trimws(LABRESN)), NA_character_),
      LABRESC = coalesce(LABRESC, .txt),
      LABRESN = .num) %>%
    select(-.num, -.txt)
  usethis::use_data(biomarker_Plasma_Roche_Results, overwrite = TRUE)
}

## Roche supplement (pTau217 + missing samples) ----
# Same columns as biomarker_Plasma_Roche_Results.csv (+ LBRLOT); rows are appended.
supp_roche <- file.path(supp_dir, "biomarker_Plasma_Roche_supplement.csv")
if (file.exists(supp_roche)) {
  roche_supp <- read_csv(supp_roche, show_col_types = FALSE,
    col_types = cols(VISCODE = col_double(), LABRESN = col_double(),
      LABD_DAYS_CONSENT = col_double(), LABD_DAYS_T0 = col_double(),
      .default = col_character()))
  # LBRLOT (reagent lot) is only available for TPP217; the public file lacks it.
  # Sponsor-defined LB variable per CDISC naming (<= 8 chars, LB prefix); in a
  # formal SDTM submission it would go to SUPPLB with QNAM = "LBRLOT".
  if (!"LBRLOT" %in% names(biomarker_Plasma_Roche_Results))
    biomarker_Plasma_Roche_Results <- biomarker_Plasma_Roche_Results %>%
      mutate(LBRLOT = NA_character_, .after = LBMETHOD)
  stopifnot(
    "Roche pTau217 extract columns must match biomarker_Plasma_Roche_Results" =
      setequal(names(roche_supp), names(biomarker_Plasma_Roche_Results)),
    "Roche supplement duplicates BID x test results already in the public file" =
      !any(paste(roche_supp$BID, roche_supp$LBTESTCD) %in%
        paste(biomarker_Plasma_Roche_Results$BID, biomarker_Plasma_Roche_Results$LBTESTCD)))
  biomarker_Plasma_Roche_Results <- biomarker_Plasma_Roche_Results %>%
    bind_rows(roche_supp[, names(biomarker_Plasma_Roche_Results)]) %>%
    arrange(SUBSTUDY, BID, VISCODE, LBTESTCD)
  usethis::use_data(biomarker_Plasma_Roche_Results, overwrite = TRUE)
  # document the added test and result codes
  roche_dd <- external_datadic$FILE_NAME == "biomarker_Plasma_Roche_Results.csv"
  external_datadic <- external_datadic %>% mutate(
    FIELD_CODE = case_when(
      roche_dd & FIELD_NAME == "LBTESTCD" ~ paste(
        sort(unique(biomarker_Plasma_Roche_Results$LBTESTCD)), collapse = " ; "),
      roche_dd & FIELD_NAME == "LABRESC" ~ paste(
        "BLQ = BELOW LIMIT OF QUANTIFICATION ; ALQ = ABOVE LIMIT OF QUANTIFICATION",
        "; QNS = QUANTITY NOT SUFFICIENT ; INVALID RESULT = INVALID RESULT",
        "; SAMPLE NOT RECEIVED = SAMPLE NOT RECEIVED ; CONTAMINATION IN SAMPLE =",
        "CONTAMINATION IN SAMPLE"),
      TRUE ~ FIELD_CODE),
    FIELD_DESC = case_when(
      roche_dd & FIELD_NAME == "LBTESTCD" ~ paste("Short Name of Lab Test",
        "(TPP217 = Roche Elecsys plasma pTau217, added by ATRI from Roche RD003511 transfer)"),
      TRUE ~ FIELD_DESC),
    FILE_LABEL = if_else(roche_dd, paste("Biomarker - Roche Plasma Assay",
      "(incl. ATRI-added pTau217 and samples from Roche MCBG datafile transfers)"), FILE_LABEL))
  if (!any(roche_dd & external_datadic$FIELD_NAME == "LBRLOT")) {
    after <- max(which(roche_dd & external_datadic$FIELD_NAME == "LBMETHOD"))
    external_datadic <- external_datadic %>% tibble::add_row(
      FILE_NAME = "biomarker_Plasma_Roche_Results.csv",
      FILE_LABEL = external_datadic$FILE_LABEL[after],
      FIELD_NAME = "LBRLOT", FIELD_FORMAT = "text",
      FIELD_DESC = "Reagent Lot Number (available for TPP217 only)",
      FIELD_CODE = paste(sort(unique(na.omit(biomarker_Plasma_Roche_Results$LBRLOT))),
        collapse = " ; "),
      .after = after)
  }
  usethis::use_data(external_datadic, overwrite = TRUE)
  message("Appended Roche supplement to biomarker_Plasma_Roche_Results.")
} else {
  warning("Missing ", supp_roche, ": Roche supplement not added.")
}

## LEARN PET scan dates (amyloid and tau) ----
# Columns: ligand, BID, VISCODE, scan_date_DAYS_CONSENT, scan_date_DAYS_T0
# (one row per ligand x BID x VISCODE). Fills missing dates only; never overwrites.
fill_scan_dates <- function(suvr, dates) {
  stopifnot("PET date extract has duplicate BID x VISCODE rows" =
    !anyDuplicated(dates[, c("BID", "VISCODE")]))
  out <- suvr %>%
    left_join(dates %>% select(BID, VISCODE,
        .supp_consent = scan_date_DAYS_CONSENT, .supp_t0 = scan_date_DAYS_T0),
      by = c("BID", "VISCODE"), relationship = "many-to-one") %>%
    mutate(
      scan_date_DAYS_CONSENT = coalesce(scan_date_DAYS_CONSENT, .supp_consent),
      scan_date_DAYS_T0 = coalesce(scan_date_DAYS_T0, .supp_t0)) %>%
    select(-.supp_consent, -.supp_t0)
  stopifnot(nrow(out) == nrow(suvr))
  # aggregate check only: share of LEARN rows still missing a consent-relative date
  learn_miss <- with(subset(out, SUBSTUDY == "LEARN"), mean(is.na(scan_date_DAYS_CONSENT)))
  if (learn_miss > 0) warning(sprintf("%.1f%% of LEARN %s rows still lack scan dates.",
    100 * learn_miss, unique(suvr$ligand)[1]))
  out
}
supp_pet <- file.path(supp_dir, "imaging_SUVR_LEARN_dates.csv")
if (file.exists(supp_pet)) {
  pet_dates <- read_csv(supp_pet, show_col_types = FALSE,
    col_types = cols(ligand = col_character(), BID = col_character(),
      .default = col_double()))
  imaging_SUVR_amyloid <- fill_scan_dates(imaging_SUVR_amyloid,
    filter(pet_dates, ligand == "Florbetapir"))
  imaging_SUVR_tau <- fill_scan_dates(imaging_SUVR_tau,
    filter(pet_dates, ligand == "Flortaucipir"))
  usethis::use_data(imaging_SUVR_amyloid, overwrite = TRUE)
  usethis::use_data(imaging_SUVR_tau, overwrite = TRUE)
  message("Filled LEARN scan dates in imaging_SUVR_amyloid and imaging_SUVR_tau.")
} else {
  warning("Missing ", supp_pet, ": LEARN PET scan dates not added.")
}

## Known issues in the public download (documented on help pages) ----
# Track at https://github.com/atri-biostats/A4LEARN/issues; also listed in NEWS.md.
issues_url <- "https://github.com/atri-biostats/A4LEARN/issues"
for (ff in c("imaging_Tau_PET_Stanford.csv", "imaging_Tau_PET_PetSurfer.csv")) {
  in_file <- external_datadic$FILE_NAME == ff
  if (!any(in_file & external_datadic$FIELD_NAME == "VISCODE")) {
    after <- max(which(in_file & external_datadic$FIELD_NAME == "BID"))
    external_datadic <- external_datadic %>% tibble::add_row(
      FILE_NAME = ff, FILE_LABEL = external_datadic$FILE_LABEL[after],
      FIELD_NAME = "VISCODE", FIELD_FORMAT = "text",
      FIELD_DESC = paste("Visit code. KNOWN ISSUE: coded 2 for all records, which does",
        "not match tau PET visit codes in imaging_SUVR_tau. Each participant has one",
        "scan, which appears to be the baseline tau PET (earliest imaging_SUVR_tau scan:",
        "VISCODE 4 in A4, 6 in LEARN) but this is not confirmed. No scan timing",
        "variables are provided. See", issues_url),
      .after = after)
  }
}
ecg_t <- external_datadic$FILE_NAME == "clrm_ecg.csv" &
  external_datadic$FIELD_NAME %in% c("TSTDTM_DAYS_CONSENT", "TSTDTM_DAYS_T0")
external_datadic$FIELD_DESC[ecg_t] <- paste(external_datadic$FIELD_DESC[ecg_t],
  "KNOWN ISSUE: missing for all records in the current download; use LBDTM_* for",
  "timing. See", issues_url)
usethis::use_data(external_datadic, overwrite = TRUE)

# Code ptdemog ----

get_levels <- function(x){
  as.numeric(unlist(lapply(strsplit(unlist(strsplit(subset(
    clinical_datadic, FIELD_NAME==x)$FIELD_CODE, ';')), '='), function(y) y[1])))
}
get_labels <- function(x){
  unlist(lapply(strsplit(unlist(strsplit(subset(
    clinical_datadic, FIELD_NAME==x)$FIELD_CODE, ';')), '='), function(y) y[2]))
}

ptdemog <- ptdemog %>%
  mutate(
    PTGENDER = factor(PTGENDER, 
      levels = get_levels('PTGENDER'),
      labels = get_labels('PTGENDER')),
    PTETHNIC = factor(PTETHNIC, 
      levels = get_levels('PTETHNIC'),
      labels = get_labels('PTETHNIC')),
    PTMARRY = factor(PTMARRY, 
      levels = get_levels('PTMARRY'),
      labels = get_labels('PTMARRY')),
    PTNOTRT = factor(PTNOTRT, 
      levels = get_levels('PTNOTRT'),
      labels = get_labels('PTNOTRT')))

race.levs <- get_levels('PTRACE')
race.labs <- get_labels('PTRACE')
for (i in 1:length(race.levs)){
  ptdemog[!is.na(ptdemog$PTRACE),  paste('PTRACE:',race.labs[i])] <- 0
  ptdemog[grep(race.levs[i], ptdemog$PTRACE, fixed = TRUE), paste('PTRACE:',race.labs[i])] <- 1
}

usethis::use_data(ptdemog, overwrite = TRUE)

# Code SUBJINFO ----

SUBJINFO <- SUBJINFO %>%
  mutate(
    AGECAT = case_when(AGEYR < 65 ~ "Age < 65",
      AGEYR >= 65 & AGEYR < 75 ~ "65 <= Age < 75",
      AGEYR >= 75 & AGEYR < 85 ~ "75 <= Age < 85",
      AGEYR >= 85 ~ "Age >= 85"),
    SEX = factor(case_when(
      SEX == 1 ~ "Female",
      SEX == 2 ~ "Male"), levels = c("Male", "Female")),
    RACE = case_when(RACE == 1 ~ "White",
      RACE == 2 ~ "Black or African American",
      RACE == 58 ~ "Asian",
      RACE == 79 ~ "Native Hawaiian or Other Pacific Islander",
      RACE == 84 ~ "American Indian or Alaskan Native",
      RACE == 97 ~ "Unknown or Not Reported",
      RACE == 100 ~ "More than one race"),
    MARITAL = case_when(MARITAL == 2 ~ "Divorced",
      MARITAL == 4 ~ "Never married",
      MARITAL == 5 ~ "Widowed",
      MARITAL == 11 ~ "Married",
      MARITAL == 97 ~ "Unknown or Not Reported"),
    ETHNIC = case_when(ETHNIC == 50 ~ "Hispanic or Latino",
      ETHNIC == 56 ~ "Not Hispanic or Latino",
      ETHNIC == 97 ~ "Unknown or Not reported"),
    ALCHLBL = case_when(ALCHLBL == 0 ~ "No",
      ALCHLBL == 1 ~ "Yes"),
    CFBL = case_when(CFBL == 0 ~ "No",
      CFBL == 1 ~ "Yes"),
    TBBL = case_when(TBBL == 0 ~ "No",
      TBBL == 1 ~ "Yes"),
    WRKRET = case_when(WRKRET == 1 ~ "Yes",
      WRKRET == 0 ~ "No",
      WRKRET == 96 ~ "Not Applicable"),
    APOEGNPRSNFLG = case_when(APOEGNPRSNFLG == 1 ~ "Yes",
      APOEGNPRSNFLG == 0 ~ "No"),
    AGEYR = as.numeric(AGEYR),
    SUVRCER = as.numeric(SUVRCER),
    AMYLCENT = as.numeric(AMYLCENT),
    EDCCNTU = as.numeric(EDCCNTU),
    COGDSSTTSV6 = as.numeric(COGDSSTTSV6),
    COGLMDRTSV6 = as.numeric(COGLMDRTSV6),
    TX = factor(TX, levels = c("Placebo", "Solanezumab")))
    # COMPLETER = case_when(
    #   SUBJCOMPTR == 1 ~ "Completer",
    #   TRUE ~ "Dropout"))

usethis::use_data(SUBJINFO, overwrite = TRUE)

# Code imaging_PET_VA ----
imaging_PET_VA <- imaging_PET_VA  %>%
  mutate(
    elig_vi_1 = factor(elig_vi_1, 
      levels = c('negative', 'positive'),
      labels = c('Negative', 'Positive')),
    elig_vi_2 = factor(elig_vi_2, 
      levels = c('negative', 'positive'),
      labels = c('Negative', 'Positive')),
    overall_score = factor(overall_score, 
      levels = c('negative', 'positive'),
      labels = c('Negative', 'Positive')))
  
usethis::use_data(imaging_PET_VA, overwrite = TRUE)
