# =============================================================================
# R/07_generate_figures.R -- Figure assembly and optional catalogue figures
# -----------------------------------------------------------------------------
# Figures 1, 2, 3-6 (as separate files), S1, S2 and the worm plots are drawn by
# R/05 and R/06 with the unchanged analysis.R code ("original" style, the
# figures as published).
#
# This stage adds:
#   1. outputs/figures/Figure_3_combined_upright_2x2.jpg (figure_formats, default JPEG only)
#      the four headline panels arranged as in trim_v1 Figure 3:
#        (a) CMJ jump height        (b) drop-jump RSI
#        (c) single-leg peak power  (d) SLDJ peak landing force
#      Each panel keeps its own female (A) and male (B) sub-panels.
#   2. If opts$figure_style == "mono": greyscale versions of Figures 1, 2,
#      3-6 panels, S1 and S2 in outputs/figures/mono/ (same data and geometry,
#      grey fills instead of blue/orange).
#   3. If opts$plot_all_935: one PNG per catalogue model (as catalogue_figures.R).
# =============================================================================

panel_files <- c(a = "Figure_3_cmj_jump_height", b = "Figure_4_drop_jump_rsi",
                 c = "Figure_5_single_leg_peak_power", d = "Figure_6_sldj_peak_landing_force")

build_centile_panels <- function() {
  # Same drawing code as analysis.R section 8, returning the patchwork panels
  # instead of saving them, so the combined figure uses identical panels.
  figs <- list()
  for (fig in unique(main_ok$figure)) {
    rows <- filter(main_ok, figure == fig)
    panels <- map(seq_len(nrow(rows)), \(i) {
      r <- rows$result[[i]]
      curves <- pivot_longer(r$centiles, all_of(centile_labels), names_to = "centile", values_to = "value") |>
        left_join(centile_style, by = "centile") |> mutate(centile = factor(centile, centile_labels))
      bands <- filter(bootstrap_precision, figure == fig, gender == rows$gender[i], centile %in% c("P3", "P50", "P97"))
      step <- diff(r$centiles$age[1:2]) / 2
      segments <- curves |>
        mutate(x0 = pmax(age - step, min(age)), x1 = pmin(age + step, max(age)),
               y0 = approx(age, value, x0)$y, y1 = approx(age, value, x1)$y,
               precision = factor(if_else(age %in% rows$precise_ages[[i]], "Meets precision benchmark", "Below precision benchmark"),
                                  levels = c("Meets precision benchmark", "Below precision benchmark")),
               .by = centile)
      band_outer <- if (identical(opts$figure_style, "mono")) "#E0E0E0" else "#CFE0EE"
      band_mid   <- if (identical(opts$figure_style, "mono")) "#BDBDBD" else "#9DC3E0"
      ggplot() +
        geom_ribbon(data = filter(bands, centile != "P50"), aes(age, ymin = lower_95, ymax = upper_95, group = centile),
                    fill = band_outer) +
        geom_ribbon(data = filter(bands, centile == "P50"), aes(age, ymin = lower_95, ymax = upper_95), fill = band_mid) +
        geom_point(data = r$data, aes(age, y), colour = "grey45", size = 0.45, shape = 16) +
        geom_segment(data = segments, aes(x0, y0, xend = x1, yend = y1, linetype = centile, linewidth = centile,
                                          colour = precision)) +
        geom_segment(data = tibble(precision = factor(levels(segments$precision), levels(segments$precision)),
                                   x = min(segments$x0), y = segments$y0[1]),
                     aes(x, y, xend = x, yend = y, colour = precision)) +
        scale_colour_manual(values = c("Meets precision benchmark" = "black", "Below precision benchmark" = "grey60"),
                            limits = levels(segments$precision), name = NULL,
                            guide = if (i == nrow(rows)) guide_legend(order = 2, nrow = 2,
                                      override.aes = list(linetype = "solid", linewidth = 0.8)) else "none") +
        scale_linetype_manual(values = set_names(centile_style$linetype, centile_labels), name = "Centile",
                              guide = guide_legend(order = 1, nrow = 2)) +
        scale_linewidth_manual(values = set_names(centile_style$linewidth, centile_labels), name = "Centile",
                               guide = guide_legend(order = 1, nrow = 2)) +
        coord_cartesian(ylim = range(c(r$data$y, unlist(r$centiles[centile_labels])), na.rm = TRUE)) +
        labs(x = "Age (years)", y = rows$y_label[i], subtitle = rows$gender[i]) +
        theme_jss() + theme(plot.subtitle = element_text(size = 9, face = "bold"))
    })
    # sex is shown by the bold "Female"/"Male" subtitles (the manuscript letters the
    # four constructs (a)-(d); the earlier in-panel (A)/(B) tags clashed with those)
    figs[[as.character(fig)]] <- wrap_plots(panels, ncol = 2, guides = "collect") &
      theme(legend.position = "bottom")
  }
  figs
}

if (isTRUE(opts$run_figures) && exists("main_ok")) {
  centile_panels <- build_centile_panels()
  keys <- names(centile_panels)
  if (length(keys) == 4) {
    # legends: one shared legend across the full width under the four panels
    # (a legend under one half-width panel is cut off at the right edge)
    no_legend <- function(p) p & theme(legend.position = "none")
    legend_grob <- function(p) {
      g <- ggplotGrob(p)
      i <- which(grepl("^guide-box", g$layout$name) &
                   !vapply(g$grobs, function(x) inherits(x, "zeroGrob"), logical(1)))
      g$grobs[[i[1]]]
    }
    # letter each construct panel (a)-(d); tags set on the panels themselves,
    # because plot_annotation(tag_levels) labels the individual sex plots instead
    untagged_panels <- centile_panels   # separate panel files keep their original look
    for (k in seq_along(keys)) {
      centile_panels[[keys[k]]] <- centile_panels[[keys[k]]] +
        labs(tag = paste0("(", letters[k], ")")) &
        theme(plot.tag = element_text(size = 11, face = "bold"))
    }
    # the male CMJ panel carries both legends (centile line styles and precision)
    legend_panel <- centile_panels[[keys[1]]][[2]] +
      guides(colour = guide_legend(order = 2, nrow = 2, override.aes = list(linetype = "solid", linewidth = 0.8)),
             linetype = guide_legend(order = 1, nrow = 2), linewidth = guide_legend(order = 1, nrow = 2)) +
      theme_jss() + theme(legend.position = "bottom")
    shared_legend <- wrap_elements(full = legend_grob(legend_panel))
    combined <- ((no_legend(centile_panels[[keys[1]]]) | no_legend(centile_panels[[keys[2]]])) /
                 (no_legend(centile_panels[[keys[3]]]) | no_legend(centile_panels[[keys[4]]])) /
                 shared_legend) +
      plot_layout(heights = c(1, 1, 0.14))
    # upright page: 170 mm wide, about 200 mm high
    save_figure(combined, out$figures, "Figure_3_combined_upright_2x2", width = 170, height = 200)
    log_msg("Combined Figure 3 written to ", out$figures)
  } else {
    log_msg("Combined Figure 3 skipped: ", length(keys), " of 4 headline panels available", level = "WARN")
  }

  if (identical(opts$figure_style, "mono")) {
    mono_dir <- file.path(out$figures, "mono")
    for (k in keys) {
      save_figure(untagged_panels[[k]], mono_dir,
                  sprintf("%s_mono", panel_files[as.integer(k) - 2]), height = 95)
    }
    log_msg("Greyscale headline panels written to ", mono_dir)
  }
}

# ---- Optional catalogue figures (as catalogue_figures.R) ---------------------
if (isTRUE(opts$plot_all_935)) {
  catalogue_file <- file.path(out$models, "catalogue.rds")
  if (!file.exists(catalogue_file)) {
    log_msg("Catalogue figures skipped: ", catalogue_file, " not found", level = "WARN")
  } else {
    catalogue_ok <- readRDS(catalogue_file) |> filter(!map_lgl(result, is.null))
    labels <- read_csv(file.path(out$tables_supp, "Table_S1_catalogue_diagnostics.csv"), show_col_types = FALSE) |>
      select(test_type, gender, variable, family, n_tests, n_athletes, sample_label, pass_all)
    dir_catalogue <- file.path(out$figures, "catalogue")
    dir_create_safe(dir_catalogue)
    file_stem <- function(test_type, gender, variable) {
      str_replace_all(paste(test_type, gender, variable, sep = "_"), "[^A-Za-z0-9]+", "_") |> str_remove("_$")
    }
    catalogue_figure <- function(row) {
      d <- model_data(row$test_type, row$gender, row$variable)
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
    figures <- catalogue_ok |> left_join(labels, by = c("test_type", "gender", "variable"))
    log_msg("Drawing ", nrow(figures), " catalogue figures into ", dir_catalogue)
    written <- map_int(seq_len(nrow(figures)), \(i) {
      row <- figures[i, ]
      tryCatch({
        save_figure(catalogue_figure(row), dir_catalogue,
                    file_stem(row$test_type, row$gender, row$variable), width = 120, height = 90)
        1L
      }, error = \(e) { log_msg("catalogue figure failed (", row$variable, "): ", conditionMessage(e), level = "WARN"); 0L })
    }) |> sum()
    figures |>
      transmute(test_type, gender, variable, family, n_tests, n_athletes, sample_label, pass_all,
                file = paste0(file_stem(test_type, gender, variable), ".", figure_formats[1])) |>
      write_csv(file.path(dir_catalogue, "index.csv"))
    log_msg("Catalogue figures written: ", written, " (", nrow(figures) - written, " failed)")
  }
}

# ---- JPEG conversion of figures written by earlier stages or earlier runs -------
# Figures 1-6, S1, S2 are drawn in stages 5-6 and the worm plots in stage 5. When stage 7 is
# run on its own (--stages=7), or when an earlier run left EPS/TIFF/PDF/PNG files, every
# figure PDF that has no JPEG yet is converted to JPEG (600 dpi, quality 100), and the
# non-JPEG copies are removed unless their format is listed in figure_formats.
figure_dirs <- c(out$figures, out$figures_main, out$figures_supp, file.path(out$figures, "mono"),
                 out$worm_plots, file.path(out$figures, "catalogue"))
figure_dirs <- figure_dirs[dir.exists(figure_dirs)]
converted <- 0L
for (d in figure_dirs) {
  pdfs <- list.files(d, pattern = "[.]pdf$", full.names = TRUE)
  for (p in pdfs) {
    jpg <- sub("[.]pdf$", ".jpg", p)
    if ("jpg" %in% figure_formats && (!file.exists(jpg) || file.info(jpg)$mtime < file.info(p)$mtime)) {
      convert_pdf_figure(p)
      converted <- converted + 1L
    }
  }
  drop_ext <- setdiff(c("pdf", "eps", "tiff", "png"), figure_formats)
  old_files <- list.files(d, pattern = paste0("[.]", "(", paste(drop_ext, collapse = "|"), ")", "$"), full.names = TRUE)
  # only remove a non-JPEG file when its JPEG counterpart exists
  old_files <- old_files[file.exists(paste0(sub("[.][a-z]+$", "", old_files), ".jpg")) | !"jpg" %in% figure_formats]
  if (length(old_files)) unlink(old_files)
}
log_msg("Figure formats: ", paste(figure_formats, collapse = ", "), " | PDF figures converted to JPEG: ", converted)
