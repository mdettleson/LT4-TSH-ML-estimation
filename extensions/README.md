# Optional extensions

These scripts add analyses that were requested during peer review. They are **not** needed to reproduce the primary analysis. Each one runs in the **same R session as the pipeline** (they reuse its functions and results), after the pipeline has been run through the `main-loop` chunk (cached fits are fine).

| Script | What it does | Extra input you must supply |
|---|---|---|
| `table1_smd.R` | Descriptive tables with standardized differences instead of p-values: Table 1 (TSH in range vs out of range) and above range vs not above range / below range vs not below range. | none (uses `ds.full.csv`); edit the `spec` block for your variables |
| `prior_tsh_benchmark.R` | Compares the fitted models, which do not use the previous TSH, with benchmarks based on the previous TSH (6 weeks to 1 year earlier). Optionally restricted to patients whose previous TSH was in range. | `ALL_TSH`: a table of every TSH draw (`patientid`, `index_date`, `TSH_value`) |
| `alt_feature_rerun.R` | Re-runs the whole primary analysis (models, thresholds, calibration, SHAP) with one feature replaced, under a new cache name, and compares performance and SHAP rankings with the primary run. The worked example replaces LT4 dose with LT4 dose per kg. | a weight column (`WT`) for the example; or edit `alt_transform()` |
| `make_synthetic_all_tsh.R` | Builds a synthetic `ALL_TSH` table to test `prior_tsh_benchmark.R`. Random numbers only. | none |

Calibration curves, decision curve analysis and event counts are **in the main pipeline** (chunks `calibration-dca` and `event-counts`), not here, because they need nothing beyond the fitted models.

## Using them with your own data

1. Run the main pipeline on your data first (see the top-level README and `DATA_SPECIFICATION.md`).
2. Source the extension you need. Each file begins with a header listing exactly what it expects in memory, what to edit, and how long it takes.
3. Check the definitions before interpreting results:
   - `prior_tsh_benchmark.R` defines "abnormal" with `bench_uln()` and `BENCH_LLN` (the manuscript's age-adjusted upper limit and 0.4 mIU/L). Change them to your outcome definition or the benchmark will not match your outcomes.
   - `alt_feature_rerun.R` removes and adds features by name (`ALT_REMOVED`, `ALT_ADDED`) and stops if the transformation changes anything else.
   - `table1_smd.R` skips variables that are not in your data; check the level labels in `spec` against your coding.

## Things that bit us (read before running)

- **Do not leave objects in the session that share a name with a pipeline function.** An earlier version of one helper was called `auc_ci`, which silently replaced the pipeline's own `auc_ci(roc_obj)` and broke model evaluation with an unrelated-looking error. The extensions here use prefixed names (`bench_*`, `alt_*`), and `alt_feature_rerun.R` checks that `auc_ci()` is intact.
- **Never add columns to the datasets that the pipeline reads.** Every column that is not an outcome or listed in `BASE_EXCLUDE` becomes a model feature. Keep derived or auxiliary variables in separate objects.
- **Long runs and parallel workers.** `kernelshap` needs `future` workers (`plan(multisession)`); `doParallel` has no effect on it. If the working directory is on a network drive, copy the project to local disk first: workers can fail with `setwd()` errors when the directory is a stale network path. Check responsiveness with `future::value(future::future(Sys.getpid()))`. On macOS keep the machine awake (`caffeinate -dimsu`).
- **Do not share the cache folders.** They contain fitted caret objects that embed training data.

## What is deliberately not here

The manuscript also examined the care setting (inpatient or hospital-based, clinic-based, unknown) of each TSH using institutional encounter tables. That analysis depends on local data structures (department codes, an appointment-level encounter file with a join fan-out and a change of source in 2016 to 2017) that will not transfer to other sites, so the code is not provided. If you want a care-setting descriptive analysis, build it from your own ADT or encounter data, keep it out of the model features, and validate how completely stays are captured before interpreting "no encounter" as "not hospitalized".
