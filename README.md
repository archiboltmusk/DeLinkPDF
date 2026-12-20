# DeLinkPDF

A fast, lossless, **100% offline** native macOS utility (SwiftUI app + CLI) to detect and strip watermark hyperlinks and stamp annotations from PDFs — built purely on Apple's `PDFKit` with zero external dependencies.

## Features

- **Smart repeated-domain detection:** Automatically flags clickable watermark URLs that repeat across pages (configurable coverage threshold, default `>= 50%`) so legitimate reference links in textbooks and papers stay intact.
- **Preserves internal navigation:** Keeps table-of-contents and internal page-jump links intact by default.
- **Selective or full cleanup:** Filter by domain substring, case-insensitive regex, auto-detected repeated domains, or strip all external links at once.
- **Stamp / watermark annotation cleanup:** Removes matching `Stamp` / `Watermark` annotations (or all of them with `--strip-stamps`).
- **Safe by default:** Saves `*-clean.pdf` alongside the original, with `--dry-run`, `--out-dir`, and atomic `--in-place` modes.
- **Native macOS SwiftUI drag-and-drop app + CLI binary (`delinkpdf`).**

## Requirements

- macOS 13.0 or later
- Swift 5.10+ (Xcode Command Line Tools)

## Build & Run

```bash
swift build -c release
```

### Run the GUI app

```bash
.build/release/DeLinkPDFApp
```

### Run the CLI (`delinkpdf`)

```bash
# Scan a PDF and inspect detected link domains & stamps
.build/release/delinkpdf --scan notes.pdf

# Auto-remove repeated watermark links appearing on >=50% of pages
.build/release/delinkpdf --auto 0.5 notes.pdf

# Remove specific domains across a folder recursively
.build/release/delinkpdf --domains oceanofpdf.com,t.me --out-dir ./cleaned ./PDFs -r

# Preview stripping every external link without modifying files
.build/release/delinkpdf --all-links --dry-run handout.pdf

# Strip all stamp/watermark annotations and overwrite atomically
.build/release/delinkpdf --strip-stamps --in-place file.pdf
```

### Optional: Install CLI globally

```bash
cp .build/release/delinkpdf /usr/local/bin/delinkpdf
```

## Testing

```bash
swift test
```

## Notes on Flattened Watermarks

DeLinkPDF performs **lossless structural annotation removal** (hyperlinks, URL actions, and stamp/watermark annotations) without rasterizing pages or degrading text/vector quality. Watermarks that have been permanently flattened into page raster pixels cannot be removed losslessly without image editing.

## License

MIT License
