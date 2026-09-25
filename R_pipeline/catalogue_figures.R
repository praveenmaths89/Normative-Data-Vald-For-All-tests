# -----------------------------------------------------------------------------
# catalogue_figures.R -- a centile figure for every model in the catalogue
#
# The paper carries curves for the eight headline models only; the other ~930
# are published as tables (S1 and S5). This script draws all of them as PNGs for
# the data deposit, so a reader can see any metric's curves without refitting
# anything.
#
# It reads what analysis.R already saved (outputs/models/catalogue.rds) and
# refits nothing. analysis.R is not modified or re-run.
#
# Usage: run this file after a full analysis.R run. ~20-30 minutes for ~935
#        figures, written to outputs/figures/catalogue/.
# -----------------------------------------------------------------------------

library(here)

# Sections 0-4 of analysis.R give the settings, plotting theme and model_data();
# nothing below section 5 is sourced, so no model is refitted.
source_upto <- function(file, marker) {
  lines   <- readLines(file)
  stop_at <- grep(marker, lines, fixed = TRUE)[1] - 1
  code    <- sub("^check_vald_for_new_data <- TRUE", "check_vald_for_new_data <- FALSE", lines[seq_len(stop_at)])
  eval(parse(text = code), envir = globalenv())
}
source_upto(here("analysis.R"), "# 5a. Choose the spline basis")

# the centile line styles live with the paper's figures in section 8; take the
# definition from there so the archive matches Figures 3-6 exactly
source_block <- function(file, from, to) {
  lines <- readLines(file)
  i <- grep(from, lines, fixed = TRUE)[1]
  j <- grep(to, lines, fixed = TRUE)
  eval(parse(text = lines[i:(j[j >= i][1])]), envir = globalenv())
}
source_block(here("analysis.R"), "centile_style <- tibble(", "linewidth = c(")

catalogue_file <- file.path(out$models, "catalogue.rds")
if (!file.exists(catalogue_file)) stop("Run analysis.R first: ", catalogue_file, " does not exist")
catalogue <- readRDS(catalogue_file) |> filter(!map_lgl(result, is.null))
labels    <- read_csv(file.path(out$tables_supp, "Table_S1_catalogue_diagnostics.csv"), show_col_types = FALSE) |>
  select(test_type, gender, variable, family, n_tests, n_athletes, sample_label, pass_all)

dir_catalogue <- file.path(dir_out, "figures", "catalogue")
dir.create(dir_catalogue, recursive = TRUE, showWarnings = FALSE)

# one file name per model, safe on every file system
file_stem <- function(test_type, gender, variable) {
  str_replace_all(paste(test_type, gender, variable, sep = "_"), "[^A-Za-z0-9]+", "_") |> str_remove("_$")
}

# same look as Figures 3-6: observations in grey, the seven centiles as lines.
# The catalogue has no bootstrap, so there are no bands and no precision
# shading; the sample and its CLSI label are given in the subtitle instead.
catalogue_figure <- function(row) {
  d      <- model_data(row$test_type, row$gender, row$variable)
  curves <- row$result[[1]]$centiles |>
    pivot_longer(all_of(centile_labels), names_to = "centile", values_to = "value") |>
    left_join(centile_style, by = "centile") |>
    mutate(centile = factor(centile, centile_labels))
  ggplot() +
    geom_point(data = d, aes(age, y), colour = "grey45", size = 0.45, shape = 16) +
    geom_line(data = curves, aes(age, value, linetype = centile, linewidth = centile)) +
    scale_linetype_manual(values = set_names(centile_style$linetype, centile_labels), name = "Centile") +
    scale_linewidth_manual(values = set_names(centile_style$linewidth, centile_labels), name = "Centile") +
    coord_cartesian(ylim = range(c(d$y, unlist(row$result[[1]]$centiles[centile_labels])), na.rm = TRUE)) +
    labs(x = "Age (years)", y = str_replace_all(row$variable, "_", " "),
         title = str_replace_all(row$variable, "_", " "),
         subtitle = sprintf("%s, %s | %d tests, %d athletes | %s | %s",
                            row$test_type, tolower(row$gender), row$n_tests, row$n_athletes,
                            row$family, row$sample_label)) +
    theme_jss() +
    theme(plot.title = element_text(size = 9, face = "bold"), plot.subtitle = element_text(size = 8))
}

figures <- catalogue |>
  left_join(labels, by = c("test_type", "gender", "variable")) |>
  mutate(row = row_number())

message("Drawing ", nrow(figures), " catalogue figures into ", dir_catalogue)
written <- map_int(seq_len(nrow(figures)), \(i) {
  row  <- figures[i, ]
  name <- file_stem(row$test_type, row$gender, row$variable)
  ok <- tryCatch({
    ggsave(file.path(dir_catalogue, paste0(name, ".png")), catalogue_figure(row),
           width = 120, height = 90, units = "mm", dpi = 300)
    1L
  }, error = \(e) { if (i <= 3) message("  failed (", row$variable, "): ", conditionMessage(e)); 0L })
  if (i %% 50 == 0) message("  ", i, " of ", nrow(figures))
  ok
}, .progress = TRUE) |> sum()

message("Written: ", written, " figures (", nrow(figures) - written, " failed)")

# an index so the archive can be navigated without opening every file
figures |>
  transmute(test_type, gender, variable, family, n_tests, n_athletes, sample_label, pass_all,
            file = paste0(file_stem(test_type, gender, variable), ".png")) |>
  write_csv(file.path(dir_catalogue, "index.csv"))
message("Index written to ", file.path(dir_catalogue, "index.csv"))
