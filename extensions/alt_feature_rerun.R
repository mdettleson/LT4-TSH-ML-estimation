# ══════════════════════════════════════════════════════════════════════════════
# OPTIONAL EXTENSION: RE-RUN THE PRIMARY ANALYSIS WITH AN ALTERNATIVE FEATURE
#
# Worked example (used for the manuscript revision): replace LT4 dose (mcg) with LT4
# dose per kg of body weight (mcg/kg) and ask whether discrimination, the winning
# model, or the SHAP rankings change. Edit the "TRANSFORMATION" block to try any other
# feature swap (e.g. a different unit, a log transform, dropping a feature).
#
# How it works: it runs the pipeline's OWN main-loop chunk (models, locked Youden
# thresholds, Platt calibration where applicable, SHAP) on a modified copy of one
# dataset stored under a NEW name, so all cache files are separate and the primary
# results are never overwritten. It then compares performance (paired DeLong, Holm)
# and SHAP rankings with the primary run and writes two CSVs.
#
# ── BEFORE RUNNING (same R session as the primary analysis) ──────────────────
#  1. Run the pipeline through the main-loop chunk so results_list, roc_list,
#     shap_list, DATASETS, CACHE_DIR and the helper functions are in memory.
#  2. setwd() to the pipeline folder (the one containing the cache folder) - on a
#     network drive, copy the folder to local disk first; parallel workers can fail
#     when the working directory is a stale network path.
#  3. Keep the machine awake (macOS: `caffeinate -dimsu` in Terminal). Expect the
#     run to take as long as the primary main loop for one dataset; SHAP dominates.
#  4. Check the parallel backends respond (kernelshap needs future workers):
#       future::value(future::future(Sys.getpid()))
#  5. Do not leave other objects named like pipeline functions in the session (this
#     happened once with a helper called auc_ci and silently broke evaluate_model()).
# Cached fits are kept if the run stops, so re-sourcing resumes.
# ══════════════════════════════════════════════════════════════════════════════
library(tidyverse)
library(pROC)
library(knitr)

RMD_FILE   <- "ML_pipeline_08_for_repo.Rmd"   # path to the pipeline Rmd
ALT_BASE   <- "full"                          # dataset to modify (a name in DATASETS)
ALT_NAME   <- "altkg"                         # NEW dataset name -> new cache keys
ALT_REMOVED <- "levo_dose"                    # feature(s) removed by the transformation
ALT_ADDED   <- "levo_dose_kg"                 # feature(s) added by the transformation
OUT_DIR    <- CACHE_DIR                       # where the comparison CSVs are written

# ── TRANSFORMATION: edit this to try a different feature swap ────────────────
alt_transform <- function(df) {
  df %>%
    mutate(levo_dose_kg = levo_dose / WT) %>%   # dose per kg (needs a weight column, WT)
    select(-levo_dose)
}

# ── Safety checks ────────────────────────────────────────────────────────────
stopifnot("run from the pipeline folder: the Rmd was not found (set RMD_FILE)" = file.exists(RMD_FILE),
          "CACHE_DIR does not exist" = dir.exists(CACHE_DIR))
for (obj in c("results_list", "roc_list", "shap_list", "DATASETS", "OUTCOMES", "model_key_map"))
  if (!exists(obj)) stop("'", obj, "' is not in memory: run the pipeline through the main-loop chunk first")
if (!identical(names(formals(auc_ci)), "roc_obj"))
  stop("auc_ci() has been overwritten in this session. Re-run the pipeline's 'helper-functions' chunk, then re-source this script.")

n_caret  <- foreach::getDoParWorkers()   # caret CV folds (1 = sequential: fine)
n_future <- future::nbrOfWorkers()       # kernelshap SHAP (EN and RF): this one matters
cat(sprintf("Parallel workers: %d (caret / foreach), %d (kernelshap / future)\n", n_caret, n_future))
if (n_future < 2)
  warning("Only ", n_future, " future worker(s): SHAP will be MUCH slower. Run ",
          "future::plan(future::multisession, workers = parallelly::availableCores() - 1) first.",
          call. = FALSE, immediate. = TRUE)

# ── 0. Keep the primary results safe ─────────────────────────────────────────
results_main <- results_list; roc_main <- roc_list; shap_main <- shap_list
DATASETS_main <- DATASETS
saveRDS(list(results = results_main, roc = roc_main), file.path(OUT_DIR, "primary_results_backup.rds"))

# ── 1. Modified dataset (built from the primary analysis's own copy) ─────────
alt_df <- alt_transform(DATASETS_main[[ALT_BASE]])
stopifnot("the transformation changed more than ALT_REMOVED / ALT_ADDED" =
            setequal(setdiff(names(alt_df), ALT_ADDED), setdiff(names(DATASETS_main[[ALT_BASE]]), ALT_REMOVED)),
          "no rows may be added or dropped" = nrow(alt_df) == nrow(DATASETS_main[[ALT_BASE]]))
DATASETS <- setNames(list(alt_df), ALT_NAME)

# ── 2. Pull the main-loop chunk out of the Rmd and run it ────────────────────
purled <- tempfile(fileext = ".R")
knitr::purl(RMD_FILE, output = purled, documentation = 1, quiet = TRUE)
ln    <- readLines(purled)
marks <- grep("^## ----", ln)
start <- grep("^## ----main-loop", ln)
stopifnot("chunk 'main-loop' not found in the Rmd" = length(start) == 1)
stop_i    <- if (any(marks > start)) min(marks[marks > start]) - 1 else length(ln)
loop_code <- parse(text = ln[(start + 1):stop_i])

cat(sprintf("\n>>> Alternative-feature run started %s\n", format(Sys.time())))
run_ok <- FALSE
tryCatch({
  eval(loop_code, envir = globalenv())     # sets results_list, roc_list, shap_list
  run_ok <- TRUE
}, finally = {
  # whatever happened, capture the new results and restore the primary ones
  results_alt <- results_list; roc_alt <- roc_list; shap_alt <- shap_list
  saveRDS(list(results = results_alt, roc = roc_alt), file.path(OUT_DIR, paste0(ALT_NAME, "_results.rds")))
  results_list <- results_main; roc_list <- roc_main; shap_list <- shap_main
  DATASETS <- DATASETS_main
  cat(sprintf(">>> Primary objects restored. Run %s at %s\n",
              if (run_ok) "COMPLETED" else "STOPPED EARLY (cached fits are kept; rerun to resume)",
              format(Sys.time())))
})

# ── 3. Performance: primary vs alternative ───────────────────────────────────
perf_main <- bind_rows(results_main) %>% filter(dataset == ALT_BASE)
perf_alt  <- bind_rows(results_alt)  %>% filter(dataset == ALT_NAME)

alt_cmp <- inner_join(perf_main, perf_alt, by = c("outcome", "model"), suffix = c("_main", "_alt")) %>%
  rowwise() %>%
  mutate(
    r_old = list(roc_main[[paste0(ALT_BASE, "_", outcome, "_", model_key_map[[model]])]]),
    r_new = list(roc_alt [[paste0(ALT_NAME, "_", outcome, "_", model_key_map[[model]])]]),
    same_test = identical(as.integer(r_old$response == "Event"), as.integer(r_new$response == "Event")),
    p_raw = roc.test(r_old, r_new, paired = TRUE, method = "delong")$p.value) %>%
  ungroup()
stopifnot("test sets differ between the primary and alternative runs" = all(alt_cmp$same_test))
alt_cmp <- alt_cmp %>% mutate(p_holm = p.adjust(p_raw, "holm"),
                              auc_diff = round(auc_num_alt - auc_num_main, 3))

alt_performance <- alt_cmp %>%
  transmute(outcome, model,
            `AUC primary` = auc_ci_main, `AUC alternative` = auc_ci_alt, `AUC diff` = auc_diff,
            `p (Holm)` = signif(p_holm, 2),
            `Sens primary` = sensitivity_main, `Sens alt` = sensitivity_alt,
            `Spec primary` = specificity_main, `Spec alt` = specificity_alt,
            `Brier primary` = brier_main, `Brier alt` = brier_alt)
cat("\n── Performance: primary vs alternative feature set ──\n")
print(alt_performance, n = Inf, width = Inf)
write_csv(alt_performance, file.path(OUT_DIR, paste0(ALT_NAME, "_performance.csv")))

alt_winners <- bind_rows(
  perf_main %>% group_by(outcome) %>% slice_max(auc_num, n = 1, with_ties = FALSE) %>%
    transmute(outcome, version = "primary", winner = model),
  perf_alt %>% group_by(outcome) %>% slice_max(auc_num, n = 1, with_ties = FALSE) %>%
    transmute(outcome, version = "alternative", winner = model))
cat("\n── Winning model per outcome ──\n"); print(alt_winners)

# ── 4. SHAP: rank of the swapped feature and top-10 features ─────────────────
alt_imp <- function(sv) sort(colMeans(abs(shapviz::get_shap_values(sv))), decreasing = TRUE)
alt_shap <- expand_grid(outcome = OUTCOMES, m = unname(model_key_map)) %>%
  rowwise() %>%
  mutate(
    i_old = list(alt_imp(shap_main[[paste0(ALT_BASE, "_", outcome, "_", m)]])),
    i_new = list(alt_imp(shap_alt [[paste0(ALT_NAME, "_", outcome, "_", m)]])),
    rank_removed = match(ALT_REMOVED[1], names(i_old)),
    rank_added   = match(ALT_ADDED[1],   names(i_new)),
    top10_main = paste(head(names(i_old), 10), collapse = ", "),
    top10_alt  = paste(head(names(i_new), 10), collapse = ", "),
    shared_top10 = length(intersect(setdiff(head(names(i_old), 10), ALT_REMOVED),
                                    setdiff(head(names(i_new), 10), ALT_ADDED)))) %>%
  ungroup() %>%
  select(outcome, model = m, rank_removed, rank_added, shared_top10, top10_main, top10_alt)
cat("\n── SHAP: rank of the swapped feature and overlap of the top 10 ──\n")
print(alt_shap %>% select(-top10_main, -top10_alt), n = Inf, width = Inf)
write_csv(alt_shap, file.path(OUT_DIR, paste0(ALT_NAME, "_shap_top10.csv")))
cat("\nSaved: ", ALT_NAME, "_performance.csv and ", ALT_NAME, "_shap_top10.csv in ", OUT_DIR, "\n", sep = "")
