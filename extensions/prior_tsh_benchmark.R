# ══════════════════════════════════════════════════════════════════════════════
# OPTIONAL EXTENSION: BENCHMARK THE MODELS AGAINST THE PREVIOUS TSH
#
# Question answered: among patients who had a previous TSH 6 weeks to 1 year before
# the index TSH, how do the fitted models (which do NOT use the previous TSH) compare
# with what the previous TSH alone tells a clinician?
#
# Benchmarks (neither uses any of the model's features):
#   1. "Prior TSH status": predict the outcome if the previous TSH was abnormal in
#      the same direction (high -> TSH_high, low -> TSH_low, either -> TSH_OOR_1).
#   2. "Prior TSH value": logistic regression on log(previous TSH) and days since the
#      previous TSH (plus a squared log term for the two-sided outcome, where risk is
#      U-shaped), cross-validated within the subset.
# Set BENCH_NORMAL_ONLY <- TRUE to restrict to patients whose previous TSH was in
# range (benchmark 1 is then constant and is dropped).
#
# Every patient is scored by a model that was not fit to them: test-set patients by
# the final model, training-set patients by their out-of-fold cross-validation
# prediction. (Hyperparameters were tuned on those folds, so the CV half is slightly
# optimistic.) AUCs are compared with paired DeLong tests, Holm-adjusted.
#
# ── WHAT YOU NEED ─────────────────────────────────────────────────────────────
#  * The pipeline run through the main-loop chunk (cached fits are fine) in the SAME
#    R session: DATASETS, OUTCOMES, SEED, CACHE_DIR, prep_model_df(), roc_list,
#    get_xgb_cv_preds().
#  * A table of EVERY TSH draw for your patients, named ALL_TSH, with columns
#       patientid   same identifier as in ds.full.csv
#       index_date  date of that TSH draw
#       TSH_value   the result
#    (the index TSH itself should be included; it is excluded automatically).
#    ds.full.csv needs patientid, index_date and TSH_age.
#  * Your reference interval: edit bench_uln() / BENCH_LLN below so that "abnormal"
#    matches the definition used for your outcome columns. The defaults reproduce
#    the manuscript (0.4 mIU/L to an age-adjusted upper limit).
#  * dplyr >= 1.1 (join_by(closest())).
#
# To test it on synthetic data, run extensions/make_synthetic_all_tsh.R first.
# Scope: written for one dataset ("full" by default); the previous-TSH variables are
# not in the model features, so no refit is needed.
# ══════════════════════════════════════════════════════════════════════════════
library(tidyverse)
library(pROC)
library(caret)

stopifnot("ALL_TSH (a table of every TSH draw) is not in memory - see the header of this file" = exists("ALL_TSH"))
for (obj in c("DATASETS", "OUTCOMES", "SEED", "roc_list", "prep_model_df"))
  if (!exists(obj)) stop("'", obj, "' not found: run the pipeline up to the main-loop chunk first")
if (!exists("CACHE_DIR")) CACHE_DIR <- "cache"

BENCH_DATASET <- "full"
BENCH_MIN_DAYS <- 42           # previous TSH 6 weeks ...
BENCH_MAX_DAYS <- 365          # ... to 1 year before the index TSH
BENCH_MODELS  <- c(enet = "Elastic Net", rf = "Random Forest", xgb = "XGBoost")
if (!exists("BENCH_EVAL_MODELS")) BENCH_EVAL_MODELS <- names(BENCH_MODELS)
# TRUE = keep only patients whose previous TSH was in range. NB: this only sets a
# DEFAULT when the variable does not exist; set it explicitly before each run.
if (!exists("BENCH_NORMAL_ONLY")) BENCH_NORMAL_ONLY <- FALSE
cat(">>> BENCH_NORMAL_ONLY =", BENCH_NORMAL_ONLY,
    if (BENCH_NORMAL_ONLY) "(previous TSH in range only)" else "(all patients with a previous TSH)", "\n")

# Reference interval: edit to match your outcome definition
BENCH_LLN <- 0.4
bench_uln <- function(age) {          # age-adjusted upper limit used in the manuscript
  dplyr::case_when(age <= 50 ~ 4.5, age <= 60 ~ 5.0, age <= 70 ~ 5.5,
                   age <= 80 ~ 6.0, age <  90 ~ 6.5, TRUE ~ 7.0)
}

bench_df <- DATASETS[[BENCH_DATASET]]

# ── 1. Previous TSH for each patient ─────────────────────────────────────────
bench_tsh_all <- ALL_TSH %>%
  mutate(tsh_date = as.Date(index_date)) %>%
  group_by(patientid, tsh_date) %>%
  summarise(prior_tsh = last(TSH_value), .groups = "drop")

bench_prior <- bench_df %>%
  mutate(idx = as.Date(index_date)) %>%
  select(patientid, idx, TSH_age) %>%
  left_join(bench_tsh_all, join_by(patientid, closest(idx > tsh_date))) %>%
  mutate(days_pre   = as.integer(idx - tsh_date),
         prior_age  = TSH_age - days_pre / 365.25,
         prior_high = as.integer(prior_tsh > bench_uln(prior_age)),
         prior_low  = as.integer(prior_tsh < BENCH_LLN),
         prior_oor  = as.integer(prior_high == 1 | prior_low == 1)) %>%
  filter(!is.na(days_pre), days_pre >= BENCH_MIN_DAYS, days_pre <= BENCH_MAX_DAYS) %>%
  filter(!BENCH_NORMAL_ONLY | prior_oor == 0) %>%
  select(patientid, prior_tsh, days_pre, prior_high, prior_low, prior_oor)

# ── 2. Held-out prediction for every patient (test set + out-of-fold CV) ─────
bench_get_heldout <- function(outcome) {
  key      <- paste(BENCH_DATASET, outcome, sep = "_")
  model_df <- prep_model_df(bench_df, outcome)

  set.seed(SEED)                      # identical call to split_data()
  train_idx <- as.vector(createDataPartition(model_df$outcome, p = 0.8, list = FALSE))
  ids_train <- bench_df$patientid[train_idx]
  ids_test  <- bench_df$patientid[-train_idx]
  y_train   <- as.integer(model_df$outcome[train_idx]  == "Event")
  y_test    <- as.integer(model_df$outcome[-train_idx] == "Event")

  map_dfr(BENCH_EVAL_MODELS, function(m) {
    roc_obj <- roc_list[[paste0(key, "_", m)]]
    if (is.null(roc_obj)) stop("roc_list entry missing: run the main loop first (", key, "_", m, ")")
    stopifnot(length(roc_obj$predictor) == length(ids_test),               # same split as the
              identical(as.integer(roc_obj$response == "Event"), y_test))  # fitted models

    fit_path <- file.path(CACHE_DIR, paste0(key, "_", m, ".rds"))
    if (!file.exists(fit_path))
      stop("Cached fit not found: ", normalizePath(fit_path, mustWork = FALSE),
           "\n  Working directory: ", getwd(), "\n  (CACHE_DIR = ", CACHE_DIR, ")")
    fit <- readRDS(fit_path)
    oof <- if (m == "xgb") {
      get_xgb_cv_preds(fit)$Event
    } else {
      fit$pred %>% group_by(rowIndex) %>% summarise(p = mean(Event), .groups = "drop") %>%
        arrange(rowIndex) %>% pull(p)
    }
    stopifnot(length(oof) == length(ids_train))

    bind_rows(tibble(patientid = ids_train, p = oof, y = y_train),
              tibble(patientid = ids_test, p = as.numeric(roc_obj$predictor), y = y_test)) %>%
      mutate(outcome = outcome, model = m)
  })
}
# Reuses held-out predictions already in memory (the XGBoost CV step is slow);
# run rm(bench_heldout) to recompute.
if (!exists("bench_heldout")) bench_heldout <- map_dfr(OUTCOMES, bench_get_heldout)

# ── 3. Evaluate ──────────────────────────────────────────────────────────────
# (prefixed names so these helpers never mask the pipeline's own functions)
bench_auc_ci <- function(y, p) {
  r  <- roc(y, p, levels = c(0, 1), direction = "<", quiet = TRUE)
  ci <- ci.auc(r, method = "delong")
  tibble(auc = as.numeric(r$auc), lo = ci[1], hi = ci[3])
}
bench_paired_p <- function(y, p1, p2) {
  roc.test(roc(y, p1, levels = c(0, 1), direction = "<", quiet = TRUE),
           roc(y, p2, levels = c(0, 1), direction = "<", quiet = TRUE),
           paired = TRUE, method = "delong")$p.value
}
bench_value_model_cv <- function(dat, quad = FALSE, k = 10) {  # benchmark 2
  set.seed(SEED)
  fml <- if (quad) y ~ log(prior_tsh) + I(log(prior_tsh)^2) + days_pre
         else      y ~ log(prior_tsh) + days_pre
  folds <- createFolds(factor(dat$y), k = k)
  p <- rep(NA_real_, nrow(dat))
  for (f in folds) {
    fit <- suppressWarnings(glm(fml, data = dat[-f, ], family = binomial))
    p[f] <- predict(fit, newdata = dat[f, ], type = "response")
  }
  p
}

bench_results <- map_dfr(OUTCOMES, function(o) {
  rule_col <- c(TSH_OOR_1 = "prior_oor", TSH_high = "prior_high", TSH_low = "prior_low")[[o]]
  if (is.na(rule_col)) stop("Add outcome '", o, "' to rule_col: which previous-TSH category predicts it?")
  base <- bench_prior %>%
    inner_join(bench_df %>% transmute(patientid, y = .data[[o]]), by = "patientid") %>%
    mutate(p_rule = .data[[rule_col]])
  base$p_value <- bench_value_model_cv(base, quad = (o == "TSH_OOR_1"))

  ml <- bench_heldout %>% filter(outcome == o, patientid %in% base$patientid)

  bind_rows(
    map_dfr(BENCH_EVAL_MODELS, function(m) {
      d_m <- ml %>% filter(model == m)
      stopifnot(!anyDuplicated(d_m$patientid))
      j <- inner_join(d_m, base %>% select(patientid, p_rule, p_value), by = "patientid")
      bench_auc_ci(j$y, j$p) %>%
        mutate(model = BENCH_MODELS[[m]],
               p_vs_rule  = if (BENCH_NORMAL_ONLY) NA_real_ else bench_paired_p(j$y, j$p, j$p_rule),
               p_vs_value = bench_paired_p(j$y, j$p, j$p_value))
    }),
    if (!BENCH_NORMAL_ONLY)
      bench_auc_ci(base$y, base$p_rule) %>% mutate(model = "Benchmark: prior TSH status"),
    bench_auc_ci(base$y, base$p_value) %>% mutate(model = "Benchmark: prior TSH value")
  ) %>% mutate(outcome = o, n = nrow(base), events = sum(base$y), .before = 1)
})

# Holm across the model comparisons, separately for each benchmark
bench_results <- bench_results %>%
  mutate(across(c(p_vs_rule, p_vs_value),
                ~ replace(.x, !is.na(.x), p.adjust(.x[!is.na(.x)], "holm")),
                .names = "{.col}_holm"))

benchmark_results <- bench_results %>%
  transmute(outcome, n, events, model,
            `AUC (95% CI)` = sprintf("%.3f (%.3f-%.3f)", auc, lo, hi),
            `p vs status rule (Holm)` = signif(p_vs_rule_holm, 2),
            `p vs value model (Holm)` = signif(p_vs_value_holm, 2)) %>%
  select(where(~ !all(is.na(.x))))

cat(sprintf("\nPatients with a previous %sTSH %d-%d days before the index TSH: %d of %d\n",
            if (BENCH_NORMAL_ONLY) "NORMAL " else "", BENCH_MIN_DAYS, BENCH_MAX_DAYS,
            nrow(bench_prior), nrow(bench_df)))
print(benchmark_results, n = Inf, width = Inf)
write_csv(benchmark_results,
          if (BENCH_NORMAL_ONLY) "prior_tsh_benchmark_normal_prior.csv" else "prior_tsh_benchmark_all_prior.csv")
