# ══════════════════════════════════════════════════════════════════════════════
# OPTIONAL EXTENSION: DESCRIPTIVE TABLES WITH STANDARDIZED DIFFERENCES (SMD)
#
# Reproduces the manuscript's descriptive tables from ds.full.csv, using
# standardized mean differences instead of p-values:
#   Table 1                : TSH in range vs TSH out of range (+ total column)
#   Supplemental comparison: above range vs not above range, and
#                            below range vs not below range
# It does not depend on the rest of the pipeline: it only needs the dataset as read
# by the pipeline (or read_csv("ds.full.csv")). Output is a data frame and CSV files;
# final journal formatting is done by hand in Word.
#
# SMD definitions (unsigned; |SMD| > 0.10 is conventionally a meaningful imbalance)
#   continuous: |mean1 - mean2| / sqrt((var1 + var2) / 2). The table SHOWS median
#               (IQR) for readability but the SMD uses means and SDs, as is common
#               (e.g. tableone); for heavily skewed variables the two can differ.
#   binary:     |p1 - p2| / sqrt((p1(1-p1) + p2(1-p2)) / 2)
#   multi-level categorical: Yang & Dalton (2012) generalization: the Mahalanobis
#               distance between the two vectors of category proportions
#               (k - 1 categories, pooled multinomial covariance). Reduces to the
#               binary formula for two categories. One SMD per variable.
# Not applicable (shown as a dash): the variable that defines the groups (TSH).
#
# TO ADAPT TO YOUR DATA: edit `spec` below (variable names, labels, level order and
# display digits). Level values must match the coding in your CSV.
# ══════════════════════════════════════════════════════════════════════════════
library(tidyverse)

if (!exists("T1_DATA")) T1_DATA <- if (exists("DATASETS")) DATASETS[["full"]] else read_csv("ds.full.csv", show_col_types = FALSE)

# ── Variable specification ───────────────────────────────────────────────────
cat_var  <- function(var, label, levels) list(type = "cat", var = var, label = label, levels = levels)
cont_var <- function(var, label, digits) list(type = "cont", var = var, label = label, digits = digits)
section  <- function(label) list(type = "section", label = label)

spec <- list(
  cat_var("age_cat", "Age (years, n, %)",
          c("<40" = "<40", "40-54" = "40 \u2013 54", "55-74" = "55 \u2013 74", "75+" = "\u226575")),
  cat_var("PAT_SEX", "Sex (n, %)", c(Female = "Female", Male = "Male")),
  cat_var("PAT_RACE", "Race (n, %)",
          c(White = "White", Black = "Black", Asian = "Asian", "Other/Unknown" = "Other/Unknown")),
  cat_var("ETHNIC", "Ethnicity (n, %)",
          c("Not Hispanic" = "Not Hispanic", Hispanic = "Hispanic", "Other/Unknown" = "Other/Unknown")),
  cat_var("year", "Year (n, %)",
          c("2008-2013" = "2008\u20132013", "2014-2019" = "2014\u20132019", "2020-2023" = "2020\u20132023")),
  cat_var("levo_dose_cat", "LT4 dose (mcg, n, %)",
          c("<=50 mcg" = "\u226450", "51-100 mcg" = "51\u2013100", "101-150 mcg" = "101\u2013150", ">150 mcg" = ">150")),
  cat_var("gap_cat", "Time between LT4 order and TSH collection (days, n, %)",
          c("42-90 days" = "42\u201390", "91-180 days" = "91\u2013180", "181-270 days" = "181\u2013270", "271-365 days" = "271\u2013365")),
  cat_var("med_cat", "Number of co-medications (n, %)",
          c("0-1" = "0\u20131", "2-3" = "2\u20133", "4-6" = "4\u20136", "7-10" = "7\u201310", ">10" = "\u226511")),
  cat_var("comorbid_cat", "Number of co-diagnoses (n, %)",
          c("0-1" = "0\u20131", "2-3" = "2\u20133", "4-5" = "4\u20135", ">5" = "\u22656")),
  section("Weight and vital signs"),
  cont_var("WT", "Weight (kg)", 1), cont_var("SBP", "Systolic BP (mmHg)", 0), cont_var("DBP", "Diastolic BP (mmHg)", 0),
  cont_var("HR", "Heart rate (beats/min)", 0), cont_var("TEMP", "Temperature (\u00b0F)", 1),
  section("Laboratory values"),
  cont_var("BUN", "Blood urea nitrogen (mg/dL)", 0), cont_var("CO2", "Bicarbonate (mmol/L)", 0),
  cont_var("Calc", "Calcium (mg/dL)", 1), cont_var("Cl", "Chloride (mmol/L)", 0),
  cont_var("Creat", "Creatinine (mg/dL)", 2), cont_var("GFR", "eGFR (mL/min/1.73 m\u00b2)", 0),
  cont_var("Gluc", "Glucose (mg/dL)", 0), cont_var("Hct", "Hematocrit (%)", 1),
  cont_var("Hgb", "Hemoglobin (g/dL)", 1), cont_var("K", "Potassium (mmol/L)", 1),
  cont_var("Na", "Sodium (mmol/L)", 0), cont_var("Plt", "Platelets (\u00d710\u00b3/\u00b5L)", 0),
  cont_var("WBC", "White blood cells (\u00d710\u00b3/\u00b5L)", 1), cont_var("ALT", "ALT (U/L)", 0),
  cont_var("AST", "AST (U/L)", 0), cont_var("Alb", "Albumin (g/dL)", 1),
  cont_var("AlkPhos", "Alkaline phosphatase (U/L)", 0), cont_var("Tbil", "Total bilirubin (mg/dL)", 1)
)
# Columns not present in your data are skipped (e.g. the low feature dataset has no labs).
spec <- Filter(function(s) s$type == "section" || s$var %in% names(T1_DATA), spec)

# ── SMD functions ────────────────────────────────────────────────────────────
smd_cont <- function(x, g) {
  a <- x[g]; b <- x[!g]
  abs(mean(a) - mean(b)) / sqrt((var(a) + var(b)) / 2)
}
smd_cat <- function(x, g, levels) {
  p1 <- sapply(levels, function(l) mean(x[g]  == l)); p2 <- sapply(levels, function(l) mean(x[!g] == l))
  if (length(levels) == 2) return(abs(p1[1] - p2[1]) / sqrt((p1[1] * (1 - p1[1]) + p2[1] * (1 - p2[1])) / 2))
  a <- p1[-length(p1)]; b <- p2[-length(p2)]
  S <- function(p) diag(p) - outer(p, p)
  d <- a - b
  as.numeric(sqrt(t(d) %*% solve((S(a) + S(b)) / 2, d)))
}

# ── Table builder ────────────────────────────────────────────────────────────
# groups: named list of logical vectors (one per displayed column)
# comparisons: list of c(group_name, comparison_group_name) for which an SMD is shown
build_table <- function(df, spec, groups, comparisons, tsh_row = TRUE, split_rows = FALSE) {
  for (cp in comparisons)                     # the SMD compares a group with its complement
    stopifnot("each comparison must be a group and its complement" = all(groups[[cp[2]]] == !groups[[cp[1]]]))
  cell_cont <- function(x, d) sprintf("%s (%s\u2013%s)", formatC(median(x), format = "f", digits = d),
                                      formatC(quantile(x, .25), format = "f", digits = d),
                                      formatC(quantile(x, .75), format = "f", digits = d))
  cell_cat  <- function(x, l) sprintf("%d (%.1f)", sum(x == l), 100 * mean(x == l))
  make_row <- function(kind, label, cells, smds) {
    out <- tibble(kind = kind, label = label)
    for (nm in names(groups)) out[[nm]] <- cells[[nm]] %||% ""
    for (cmp in names(comparisons)) out[[paste0("SMD: ", cmp)]] <- smds[[cmp]] %||% ""
    out
  }
  rows <- list()
  if (tsh_row) {
    rows[[length(rows) + 1]] <- make_row("cont", "TSH (mIU/L, median [IQR])",
      setNames(lapply(groups, function(g) cell_cont(df$TSH_value[g], 2)), names(groups)),
      setNames(as.list(rep("\u2013", length(comparisons))), names(comparisons)))
    if (split_rows)                               # above / below range counts under TSH
      for (lab in c("Above range (n, %)", "Below range (n, %)")) {
        v <- c("Above range (n, %)" = "TSH_high", "Below range (n, %)" = "TSH_low")[[lab]]
        rows[[length(rows) + 1]] <- make_row("level", lab,
          setNames(lapply(groups, function(g) { k <- sum(df[[v]][g] == 1)
            if (k == 0) "\u2013" else sprintf("%d (%.1f)", k, 100 * k / sum(g)) }), names(groups)), list())
      }
  }
  for (s in spec) {
    if (s$type == "section") { rows[[length(rows) + 1]] <- make_row("section", s$label, list(), list()); next }
    x <- df[[s$var]]
    if (s$type == "cat") {
      smds <- lapply(comparisons, function(cp) sprintf("%.2f", smd_cat(x, groups[[cp[1]]], names(s$levels))))
      rows[[length(rows) + 1]] <- make_row("head", s$label, list(), smds)
      for (l in names(s$levels))
        rows[[length(rows) + 1]] <- make_row("level", s$levels[[l]],
          setNames(lapply(groups, function(g) cell_cat(x[g], l)), names(groups)), list())
    } else {
      smds <- lapply(comparisons, function(cp) sprintf("%.2f", smd_cont(x, groups[[cp[1]]])))
      rows[[length(rows) + 1]] <- make_row("cont", s$label,
        setNames(lapply(groups, function(g) cell_cont(x[g], s$digits)), names(groups)), smds)
    }
  }
  bind_rows(rows)
}
`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

# Groups are logical vectors over the rows of T1_DATA. Each SMD compares a group with its
# complement (checked in build_table()).
D <- T1_DATA
oor <- D$TSH_OOR_1 == 1

# Table 1: total | in range | out of range ; SMD in range vs out of range
t1 <- build_table(D, spec,
                  groups      = list(Total = rep(TRUE, nrow(D)), `In range` = !oor, `Out of range` = oor),
                  comparisons = list(`In vs out of range` = c("In range", "Out of range")),
                  split_rows = TRUE)

# Supplemental comparison: above vs not above, below vs not below
hi <- D$TSH_high == 1; lo <- D$TSH_low == 1
t_ab <- build_table(D, spec,
                    groups      = list(`Above range` = hi, `Not above range` = !hi,
                                       `Below range` = lo, `Not below range` = !lo),
                    comparisons = list(`Above vs not above` = c("Above range", "Not above range"),
                                       `Below vs not below` = c("Below range", "Not below range")))

write_csv(t1,   "table1_with_smd.csv")
write_csv(t_ab, "supplement_above_below_with_smd.csv")
cat("Wrote table1_with_smd.csv and supplement_above_below_with_smd.csv\n")
print(t1, n = 20)
