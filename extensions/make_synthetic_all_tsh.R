# ==============================================================================
# make_synthetic_all_tsh.R  -- SYNTHETIC "all TSH draws" table for testing
# extensions/prior_tsh_benchmark.R
#
# Run in the same R session as the pipeline, after ds.full.csv exists (for example the
# synthetic one from make_synthetic_data.R). Creates ALL_TSH with one row for each
# patient's index TSH plus, for roughly 45% of patients, one earlier TSH 20-500 days
# before. RANDOM NUMBERS ONLY: results have no clinical meaning.
# ==============================================================================
library(tidyverse)
set.seed(11)
src <- DATASETS[["full"]]
idx_rows <- src %>% transmute(patientid, index_date = as.Date(index_date), TSH_value)
prior_rows <- src %>% slice_sample(prop = 0.45) %>%
  transmute(patientid,
            index_date = as.Date(index_date) - sample(20:500, n(), TRUE),
            TSH_value  = pmax(0.05, TSH_value * exp(rnorm(n(), 0, 0.8))))
ALL_TSH <- bind_rows(idx_rows, prior_rows)
cat("ALL_TSH:", nrow(ALL_TSH), "rows for", n_distinct(ALL_TSH$patientid), "patients\n")
