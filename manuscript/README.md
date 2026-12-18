# Manuscript tables, figures and legends

Final Word, PowerPoint and PNG versions of the manuscript's tables, figures, figure legends and online supplemental material. Everything here is aggregate (no patient-level data). Item numbers are printed in each document's title; if you want to re-create an item, the table below says which part of the repository produces it.

| Item | Produced by |
|---|---|
| Table 1 and the above-range / below-range comparison table (standardized differences) | `extensions/table1_smd.R` (final formatting done by hand in Word) |
| Table 2 and the low-feature, stratified and wide-bounds performance tables | pipeline chunks `performance-table`, `stratified-*`, `wide-bounds-*`; events from `event-counts` |
| ROC figure | pipeline chunk `roc-figures` |
| Calibration figures and decision curves | pipeline chunk `calibration-dca` |
| SHAP figures | pipeline chunks `shap-figures-main` and the figure panels chunk |
| Feature list (71 and 48 features) | `DATA_SPECIFICATION.md` and the datasets |
| Previous-TSH benchmark table | `extensions/prior_tsh_benchmark.R` |
| Care-setting table | not reproducible from this repository (site-specific encounter data; see `extensions/README.md`) |
| Model comparison tables (DeLong) | pipeline chunks `delong-tests`, `delong-table` |

The pipeline writes its own versions of most of these (see *Outputs* in the top-level README); the files here are the final, manually formatted versions used for submission.
