# =============================================================================
# R/00_utils.R -- shared helpers: logging, folders, package checks, checksums,
#                 the original cleaning helpers, figure theme, Excel export.
# =============================================================================

# ---- Logging -----------------------------------------------------------------
# Structured, timestamped log lines, also appended to outputs/logs/run_<stamp>.log
log_file <- NULL

log_msg <- function(..., level = "INFO") {
  line <- sprintf("[%s] %-5s %s", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), level, paste0(...))
  message(line)
  if (!is.null(log_file)) try(cat(line, "\n", file = log_file, append = TRUE), silent = TRUE)
  invisible(line)
}

start_log <- function(folder) {
  dir_create_safe(folder)
  log_file <<- file.path(folder, paste0("run_", format(Sys.time(), "%Y%m%d_%H%M%S"), ".log"))
  file.create(log_file)
  log_file
}

# Run one stage with timing and a clear failure message.
run_stage <- function(name, expr, env = parent.frame()) {
  log_msg("START ", name)
  t0 <- Sys.time()
  res <- tryCatch(eval(expr, envir = env), error = function(e) {
    log_msg("FAILED ", name, ": ", conditionMessage(e), level = "ERROR")
    stop(e)
  })
  dt <- as.numeric(difftime(Sys.time(), t0, units = "mins"))
  log_msg(sprintf("DONE  %s (%.2f min)", name, dt))
  invisible(res)
}

# ---- Folders and files -------------------------------------------------------
dir_create_safe <- function(paths) {
  for (p in paths) if (!dir.exists(p)) dir.create(p, recursive = TRUE, showWarnings = FALSE)
  invisible(paths)
}

require_file <- function(path, hint = "") {
  if (!file.exists(path)) {
    stop("Required file not found: ", path, if (nzchar(hint)) paste0("\n  ", hint) else "", call. = FALSE)
  }
  invisible(path)
}

# SHA-256 via the digest package when available, otherwise the system tool.
sha256_file <- function(path) {
  if (requireNamespace("digest", quietly = TRUE)) return(digest::digest(file = path, algo = "sha256"))
  if (nzchar(Sys.which("sha256sum"))) return(strsplit(system2("sha256sum", shQuote(path), stdout = TRUE), " ")[[1]][1])
  if (nzchar(Sys.which("shasum")))    return(strsplit(system2("shasum", c("-a", "256", shQuote(path)), stdout = TRUE), " ")[[1]][1])
  NA_character_
}

# ---- Package checks ----------------------------------------------------------
check_packages <- function(pkgs, stop_on_missing = TRUE) {
  missing <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly = TRUE)]
  if (length(missing)) {
    msg <- paste0("Missing R packages: ", paste(missing, collapse = ", "),
                  ". Run: Rscript install_packages.R")
    if (stop_on_missing) stop(msg, call. = FALSE) else warning(msg, call. = FALSE)
  }
  invisible(missing)
}

# ---- Original helpers from analysis.R section 0 (verbatim logic) -------------

# Round like Python / numpy (ties to even), so results match the old pipeline
round_np <- function(x, digits) round(x * 10^digits) / 10^digits

# Text values that mean "missing"
as_missing <- function(x) {
  x <- str_trim(as.character(x))
  if_else(tolower(x) %in% c("", "nan", "none", "<na>", "nat", "null"), NA_character_, x)
}

# Column names as the old pipeline stored them: spaces, brackets etc. -> "_",
# and a repeated name gets "_2", "_3", ...
storage_names <- function(x) {
  x <- str_replace_all(x, "[ ,;{}()\n\t=]", "_")
  if_else(duplicated(x), paste0(x, "_", ave(seq_along(x), x, FUN = seq_along)), x)
}

# Add new columns to a table (does nothing if there are none)
add_columns <- function(df, new) if (ncol(new) > 0) bind_cols(df, new) else df

# Age in whole days / 365.25, one decimal
age_in_years <- function(later, earlier) {
  round_np(floor(as.numeric(difftime(later, earlier, units = "days"))) / 365.25, 1)
}

# ---- Figure style (analysis.R section 4, verbatim) ---------------------------
# Figure style, following the Taylor & Francis artwork guide: standard embedded
# font (Helvetica), lines >= 0.3 pt, no transparent objects, no titles inside
# figures, units on axes. Figures print in black and white (colour online only),
# so every figure must also read in greyscale: meaning is carried by line type
# and point shape, colour only adds to it.
theme_jss <- function() {
  theme_classic(base_size = 9, base_family = "Helvetica") +
    theme(axis.text = element_text(colour = "black", size = 8),
          axis.title = element_text(size = 9),
          strip.background = element_blank(),
          strip.text = element_text(size = 9, face = "bold", hjust = 0),
          legend.position = "bottom", legend.title = element_text(size = 8),
          legend.text = element_text(size = 8), legend.key.width = unit(0.9, "cm"),
          plot.tag = element_text(size = 10, face = "bold"),
          panel.grid.major.y = element_line(colour = "grey92", linewidth = 0.3))
}

# Save a figure at print size (width in mm), in the formats listed in figure_formats
# (config/config.R). Default: JPEG only (.jpg, 600 dpi, quality 100,
# white background). analysis.R wrote .eps, .tiff (1200 dpi), .pdf and .png (300 dpi);
# those formats are still available by adding them to figure_formats.
save_figure <- function(plot, folder, name, width = 170, height = 110) {
  dir_create_safe(folder)
  for (fmt in figure_formats) {
    path <- file.path(folder, paste0(name, ".", fmt))
    if (fmt == "jpg") {
      ggsave(path, plot, width = width, height = height, units = "mm", dpi = figure_dpi_jpg,
             device = ragg::agg_jpeg, quality = figure_jpeg_quality, background = "white")
    } else if (fmt == "eps") {
      ggsave(path, plot, width = width, height = height, units = "mm", device = cairo_ps, fallback_resolution = 1200)
    } else if (fmt == "tiff") {
      ggsave(path, plot, width = width, height = height, units = "mm", dpi = figure_dpi_tiff, compression = "lzw")
    } else if (fmt == "pdf") {
      ggsave(path, plot, width = width, height = height, units = "mm", device = cairo_pdf)
    } else if (fmt == "png") {
      ggsave(path, plot, width = width, height = height, units = "mm", dpi = figure_dpi_png)
    } else {
      stop("Unknown figure format in figure_formats: ", fmt, call. = FALSE)
    }
  }
  invisible(file.path(folder, paste0(name, ".", figure_formats)))
}

# Convert an existing vector figure (PDF) to JPEG with pdftoppm (poppler-utils) or, if it is
# not installed, Ghostscript; used by
# stage 7 to turn figures written by earlier runs into JPEG without refitting anything.
convert_pdf_figure <- function(pdf_path, dpi = figure_dpi_jpg) {
  stem <- sub("[.]pdf$", "", pdf_path)
  jpg <- paste0(stem, ".jpg")
  if (nzchar(Sys.which("pdftoppm"))) {
    # poppler-utils (Linux)
    suppressWarnings(system2("pdftoppm",
      c("-jpeg", "-r", dpi, "-jpegopt", paste0("quality=", figure_jpeg_quality),
        "-singlefile", shQuote(pdf_path), shQuote(stem)), stdout = TRUE, stderr = TRUE))
  } else if (nzchar(Sys.which("gs"))) {
    # Ghostscript (macOS, e.g. /usr/local/bin/gs)
    suppressWarnings(system2("gs",
      c("-dSAFER", "-dBATCH", "-dNOPAUSE", "-sDEVICE=jpeg", paste0("-r", dpi),
        paste0("-dJPEGQ=", figure_jpeg_quality), "-dTextAlphaBits=4", "-dGraphicsAlphaBits=4",
        shQuote(paste0("-sOutputFile=", jpg)), shQuote(pdf_path)), stdout = TRUE, stderr = TRUE))
  } else {
    stop("Converting existing PDF figures to JPEG needs pdftoppm (poppler-utils) or Ghostscript (gs).",
         call. = FALSE)
  }
  if (!file.exists(jpg)) stop("Could not convert ", pdf_path, " to JPEG.", call. = FALSE)
  jpg
}

# Open a JPEG device for base-graphics figures (worm plots), honouring figure_formats.
# Returns the formats actually opened; close each with dev.off().
# The base-graphics worm plots use R's cairo JPEG device rather than ragg: on the
# macOS R 4.5.2 build, drawing gamlss worm plots (wp()) on a ragg device crashed R
# (killed, exit 137), whereas the cairo device wrote the same 600 dpi JPEG.
open_figure_devices <- function(folder, name, width_in, height_in, pointsize = 9) {
  dir_create_safe(folder)
  opened <- character(0)
  if ("jpg" %in% figure_formats) {
    jpeg(file.path(folder, paste0(name, ".jpg")), width = width_in, height = height_in,
         units = "in", res = figure_dpi_jpg, pointsize = pointsize,
         quality = figure_jpeg_quality, bg = "white", type = "cairo")
    opened <- c(opened, "jpg")
  }
  if ("pdf" %in% figure_formats) {
    pdf(file.path(folder, paste0(name, ".pdf")), width = width_in, height = height_in, family = "Helvetica", pointsize = pointsize)
    opened <- c(opened, "pdf")
  }
  if ("png" %in% figure_formats) {
    png(file.path(folder, paste0(name, ".png")), width = width_in, height = height_in, units = "in", res = 300, pointsize = pointsize)
    opened <- c(opened, "png")
  }
  opened
}

# Centile line styles used by Figures 3-6 and the catalogue figures
# (analysis.R section 8, verbatim)
centile_style <- tibble(centile = centile_labels,
                        linetype = c("dotted", "dashed", "solid", "solid", "solid", "dashed", "dotted"),
                        linewidth = c(0.4, 0.4, 0.3, 0.8, 0.3, 0.4, 0.4))

# ---- Excel export helpers (openxlsx) -----------------------------------------
# Journal-style workbook: README/metadata sheet first, navy header, frozen
# header row, filters, sensible number formats, auto column widths, footnotes.

xl_styles <- function() {
  list(
    title  = openxlsx::createStyle(fontSize = 13, textDecoration = "bold", fontColour = xl_header_fill),
    header = openxlsx::createStyle(textDecoration = "bold", fontColour = xl_header_font,
                                   fgFill = xl_header_fill, halign = "center", valign = "center",
                                   wrapText = TRUE, border = "TopBottomLeftRight", borderColour = "#FFFFFF"),
    band   = openxlsx::createStyle(fgFill = xl_band_fill),
    note   = openxlsx::createStyle(fontSize = 9, fontColour = "#404040", wrapText = FALSE),
    int    = openxlsx::createStyle(numFmt = "#,##0"),
    d1     = openxlsx::createStyle(numFmt = "0.0"),
    d2     = openxlsx::createStyle(numFmt = "0.00"),
    d3     = openxlsx::createStyle(numFmt = "0.000"),
    d4     = openxlsx::createStyle(numFmt = "0.0000"),
    pval   = openxlsx::createStyle(numFmt = "0.000")
  )
}

# Create a workbook with a README sheet.
xl_new_workbook <- function(title, readme_lines) {
  wb <- openxlsx::createWorkbook(creator = "Praveen D Chougale")
  openxlsx::addWorksheet(wb, "README", gridLines = FALSE)
  openxlsx::writeData(wb, "README", title, startRow = 1)
  openxlsx::addStyle(wb, "README", xl_styles()$title, rows = 1, cols = 1)
  openxlsx::writeData(wb, "README", data.frame(x = readme_lines), startRow = 3, colNames = FALSE)
  openxlsx::setColWidths(wb, "README", cols = 1, widths = 120)
  wb
}

# Add one tidy table as a sheet. `notes` are written under the table.
xl_add_table <- function(wb, sheet, df, title = NULL, notes = character(0), digits = NULL) {
  sheet <- substr(gsub("[\\\\/?*\\[\\]:]", "_", sheet), 1, 31)
  st <- xl_styles()
  openxlsx::addWorksheet(wb, sheet, gridLines = FALSE)
  top <- 1L
  if (!is.null(title)) {
    openxlsx::writeData(wb, sheet, title, startRow = 1)
    openxlsx::addStyle(wb, sheet, st$title, rows = 1, cols = 1)
    top <- 3L
  }
  df <- as.data.frame(df, stringsAsFactors = FALSE)
  # list columns cannot be written to Excel
  is_list <- vapply(df, is.list, logical(1))
  if (any(is_list)) df <- df[, !is_list, drop = FALSE]
  openxlsx::writeData(wb, sheet, df, startRow = top, headerStyle = st$header, withFilter = nrow(df) > 0)
  openxlsx::freezePane(wb, sheet, firstActiveRow = top + 1L)
  if (nrow(df) > 0) {
    for (j in seq_along(df)) {
      x <- df[[j]]
      if (is.numeric(x) && !is.integer(x)) {
        style <- if (!is.null(digits) && names(df)[j] %in% names(digits)) st[[paste0("d", digits[[names(df)[j]]])]] else st$d3
        if (grepl("(^|_)p$|_p_|pval", names(df)[j])) style <- st$pval
        openxlsx::addStyle(wb, sheet, style, rows = (top + 1):(top + nrow(df)), cols = j, gridExpand = TRUE, stack = TRUE)
      } else if (is.integer(x)) {
        openxlsx::addStyle(wb, sheet, st$int, rows = (top + 1):(top + nrow(df)), cols = j, gridExpand = TRUE, stack = TRUE)
      }
    }
    # alternating band on rows 2, 4, ... (skipped for one-row tables: seq(a, b, by = 2) fails when b < a)
    band_rows <- if (nrow(df) >= 2) seq(top + 2, top + nrow(df), by = 2) else integer(0)
    if (length(band_rows)) openxlsx::addStyle(wb, sheet, st$band, rows = band_rows, cols = seq_along(df),
                                              gridExpand = TRUE, stack = TRUE)
  }
  openxlsx::setColWidths(wb, sheet, cols = seq_along(df), widths = "auto")
  if (length(notes)) {
    r0 <- top + nrow(df) + 2L
    openxlsx::writeData(wb, sheet, data.frame(x = paste0("Note: ", notes)), startRow = r0, colNames = FALSE)
    openxlsx::addStyle(wb, sheet, st$note, rows = r0:(r0 + length(notes) - 1), cols = 1, stack = TRUE)
  }
  invisible(sheet)
}

xl_save <- function(wb, path) {
  dir_create_safe(dirname(path))
  openxlsx::saveWorkbook(wb, path, overwrite = TRUE)
  log_msg("Excel written: ", path)
  invisible(path)
}

# ---- Privacy guard ------------------------------------------------------------
# Columns that identify individual athletes and must never appear in a shared
# table, workbook or figure index.
pii_columns <- c("profile_id", "profileId", "athlete_name", "given_name", "family_name", "map_name",
                 "givenName", "familyName", "date_of_birth", "dateOfBirth", "athleteId", "worst_athlete",
                 "test_id", "testId", "trialId", "recordingId")

assert_no_pii <- function(df, label) {
  hit <- intersect(names(df), pii_columns)
  if (length(hit)) stop("Refusing to export ", label, ": it contains identifying columns ",
                        paste(hit, collapse = ", "), call. = FALSE)
  invisible(TRUE)
}
