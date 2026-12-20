import Foundation
import DeLinkCore

private func printUsage() {
    let usage = """
    DeLinkPDF (delinkpdf) — Lossless macOS PDF watermark-link & annotation remover

    USAGE:
      delinkpdf [options] <file-or-directory>...

    MODES:
      --scan                   Inspect PDFs and list detected link domains & stamps
      --all-links              Remove ALL external hyperlink annotations
      --auto [threshold]       Auto-remove repeated link domains appearing on >= threshold
                               fraction of pages (default: 0.5)
      --domains <a,b,c>        Comma-separated domain/substring filter to remove
      --pattern <regex>        Case-insensitive regex matched against URLs & stamp text

    OPTIONS:
      --strip-stamps           Remove ALL Stamp / Watermark annotations unconditionally
      --drop-internal          Also remove internal page-jump / TOC links (kept by default)
      --dry-run                Preview removals without writing any files
      --in-place               Atomically overwrite input PDFs instead of writing *-clean.pdf
      --out-dir <path>         Write cleaned PDFs into the specified directory
      -r, --recursive          Recursively process directories
      -h, --help               Show this help message

    EXAMPLES:
      delinkpdf --scan notes.pdf
      delinkpdf --auto 0.5 notes.pdf
      delinkpdf --domains oceanofpdf.com,t.me --out-dir ./cleaned ./PDFs -r
      delinkpdf --all-links --dry-run handout.pdf
    """
    print(usage)
}

private func collectPDFs(from paths: [String], recursive: Bool) -> [URL] {
    let fm = FileManager.default
    var results: [URL] = []

    for rawPath in paths {
        let expanded = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else {
            fputs("Warning: path not found: \(rawPath)\n", stderr)
            continue
        }

        if isDir.boolValue {
            let options: FileManager.DirectoryEnumerationOptions = recursive ? [.skipsHiddenFiles] : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: options) {
                for case let fileURL as URL in enumerator {
                    if fileURL.pathExtension.lowercased() == "pdf" {
                        results.append(fileURL)
                    }
                }
            }
        } else if url.pathExtension.lowercased() == "pdf" {
            results.append(url)
        }
    }

    return results.sorted { $0.path < $1.path }
}

private func run() {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.isEmpty || args.contains("-h") || args.contains("--help") {
        printUsage()
        exit(0)
    }

    var scanOnly = false
    var allLinks = false
    var keepInternal = true
    var domains = Set<String>()
    var regexPattern: String?
    var autoThreshold: Double?
    var stripStamps = false
    var dryRun = false
    var inPlace = false
    var outDir: URL?
    var recursive = false
    var inputPaths: [String] = []

    var i = 0
    while i < args.count {
        let arg = args[i]
        switch arg {
        case "--scan":
            scanOnly = true
        case "--all-links":
            allLinks = true
        case "--drop-internal":
            keepInternal = false
        case "--strip-stamps":
            stripStamps = true
        case "--dry-run":
            dryRun = true
        case "--in-place":
            inPlace = true
        case "-r", "--recursive":
            recursive = true
        case "--domains":
            guard i + 1 < args.count else {
                fputs("Error: --domains requires a comma-separated value\n", stderr)
                exit(1)
            }
            i += 1
            for item in args[i].split(separator: ",") {
                domains.insert(String(item).trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
        case "--pattern":
            guard i + 1 < args.count else {
                fputs("Error: --pattern requires a regex argument\n", stderr)
                exit(1)
            }
            i += 1
            regexPattern = args[i]
        case "--auto":
            if i + 1 < args.count, let value = Double(args[i + 1]) {
                i += 1
                autoThreshold = min(max(value, 0.0), 1.0)
            } else {
                autoThreshold = 0.5
            }
        case "--out-dir":
            guard i + 1 < args.count else {
                fputs("Error: --out-dir requires a directory path\n", stderr)
                exit(1)
            }
            i += 1
            let expanded = (args[i] as NSString).expandingTildeInPath
            outDir = URL(fileURLWithPath: expanded).standardizedFileURL
        default:
            if arg.hasPrefix("-") {
                fputs("Error: unknown option \(arg)\n", stderr)
                exit(1)
            }
            inputPaths.append(arg)
        }
        i += 1
    }

    let pdfs = collectPDFs(from: inputPaths, recursive: recursive)
    if pdfs.isEmpty {
        fputs("No PDF files found.\n", stderr)
        exit(1)
    }

    if scanOnly {
        for url in pdfs {
            do {
                let report = try PDFEngine.scan(url: url)
                print("FILE: \(url.lastPathComponent) (\(report.pageCount) pages)")
                print("  External links: \(report.externalLinkCount) | Internal links: \(report.internalLinkCount) | Stamp/Watermark annots: \(report.stampOrWatermarkAnnotationCount)")
                if !report.domainStats.isEmpty {
                    print("  Domains:")
                    for stat in report.domainStats {
                        let pct = Int((stat.pageCoverage * 100).rounded())
                        print("    - \(stat.domain): \(stat.linkCount) link(s) across \(stat.pageCount)/\(stat.totalPages) pages (\(pct)%)")
                    }
                }
                print("")
            } catch {
                fputs("ERROR [\(url.lastPathComponent)]: \(error.localizedDescription)\n", stderr)
            }
        }
        return
    }

    if !allLinks && domains.isEmpty && regexPattern == nil && autoThreshold == nil && !stripStamps && keepInternal {
        autoThreshold = 0.5
        print("No filter specified — defaulting to --auto 0.5 (repeated watermark links appearing on >=50% of pages).")
    }

    let options = CleanOptions(
        removeAllExternalLinks: allLinks,
        keepInternalLinks: keepInternal,
        targetDomains: domains,
        regexPattern: regexPattern,
        autoRepeatedPageCoverage: autoThreshold,
        removeMatchingStamps: true,
        removeAllStamps: stripStamps,
        dryRun: dryRun
    )

    var totalRemoved = 0
    var failedCount = 0

    for url in pdfs {
        let outputURL: URL?
        if dryRun {
            outputURL = nil
        } else if inPlace {
            outputURL = url
        } else if let outDir {
            outputURL = outDir.appendingPathComponent(url.lastPathComponent)
        } else {
            outputURL = PDFEngine.defaultOutputURL(for: url)
        }

        do {
            let result = try PDFEngine.clean(inputURL: url, outputURL: outputURL, options: options)
            totalRemoved += result.totalRemoved
            let modeLabel = dryRun ? "[DRY RUN]" : "[CLEANED]"
            let domainsText = result.matchedDomains.isEmpty ? "" : " | domains: \(result.matchedDomains.joined(separator: ", "))"
            print("\(modeLabel) \(url.lastPathComponent): removed \(result.removedExternalLinks) ext link(s), \(result.removedInternalLinks) int link(s), \(result.removedStamps) stamp(s) | kept \(result.preservedExternalLinks) ext, \(result.preservedInternalLinks) int\(domainsText)")
            if let out = result.outputURL {
                print("          -> \(out.path)")
            }
        } catch {
            failedCount += 1
            fputs("ERROR [\(url.lastPathComponent)]: \(error.localizedDescription)\n", stderr)
        }
    }

    print("\nDone. Processed \(pdfs.count) file(s), removed \(totalRemoved) item(s), failed \(failedCount).")
    if failedCount > 0 { exit(2) }
}

run()
