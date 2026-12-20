import Foundation
import PDFKit

public enum PDFEngine {
    /// Extracts normalized host/domain string from a URL.
    public static func normalizedDomain(from url: URL) -> String {
        if let host = url.host?.lowercased(), !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return url.absoluteString.lowercased()
    }

    /// Extracts an external URL from a PDFAnnotation if it is a Link pointing outside the document.
    public static func externalURL(from annotation: PDFAnnotation) -> URL? {
        if let url = annotation.url {
            return url
        }
        if let actionURL = annotation.action as? PDFActionURL {
            return actionURL.url
        }
        return nil
    }

    /// Returns true if an annotation is a Link pointing to an internal page/destination.
    public static func isInternalLink(_ annotation: PDFAnnotation) -> Bool {
        guard isLinkAnnotation(annotation) else { return false }
        if externalURL(from: annotation) != nil { return false }
        return annotation.destination != nil
            || annotation.action is PDFActionGoTo
            || annotation.action is PDFActionNamed
    }

    public static func isLinkAnnotation(_ annotation: PDFAnnotation) -> Bool {
        let type = (annotation.type ?? "").lowercased()
        return type == "link" || type == "/link"
    }

    public static func isStampOrWatermarkAnnotation(_ annotation: PDFAnnotation) -> Bool {
        let type = (annotation.type ?? "").lowercased()
        return type == "stamp" || type == "/stamp" || type == "watermark" || type == "/watermark"
    }

    /// Scans a PDF document and returns link & watermark annotation statistics.
    public static func scan(url: URL) throws -> PDFScanReport {
        guard let document = PDFDocument(url: url) else {
            throw DeLinkError.unreadablePDF(url)
        }
        if document.isLocked {
            throw DeLinkError.encryptedPDF(url)
        }

        let pageCount = document.pageCount
        var externalLinkCount = 0
        var internalLinkCount = 0
        var stampCount = 0

        var linkCountByDomain: [String: Int] = [:]
        var pagesByDomain: [String: Set<Int>] = [:]
        var sampleURLByDomain: [String: String] = [:]

        for pageIndex in 0..<pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            for annotation in page.annotations {
                if isStampOrWatermarkAnnotation(annotation) {
                    stampCount += 1
                }
                guard isLinkAnnotation(annotation) else { continue }

                if let extURL = externalURL(from: annotation) {
                    externalLinkCount += 1
                    let domain = normalizedDomain(from: extURL)
                    linkCountByDomain[domain, default: 0] += 1
                    pagesByDomain[domain, default: []].insert(pageIndex)
                    if sampleURLByDomain[domain] == nil {
                        sampleURLByDomain[domain] = extURL.absoluteString
                    }
                } else if isInternalLink(annotation) {
                    internalLinkCount += 1
                }
            }
        }

        let domainStats = linkCountByDomain.map { domain, count in
            LinkDomainStat(
                domain: domain,
                linkCount: count,
                pageCount: pagesByDomain[domain]?.count ?? 0,
                totalPages: pageCount,
                sampleURL: sampleURLByDomain[domain] ?? domain
            )
        }
        .sorted {
            if $0.pageCount != $1.pageCount { return $0.pageCount > $1.pageCount }
            if $0.linkCount != $1.linkCount { return $0.linkCount > $1.linkCount }
            return $0.domain < $1.domain
        }

        return PDFScanReport(
            url: url,
            pageCount: pageCount,
            externalLinkCount: externalLinkCount,
            internalLinkCount: internalLinkCount,
            stampOrWatermarkAnnotationCount: stampCount,
            domainStats: domainStats
        )
    }

    /// Cleans a PDF according to `options`, writing to `outputURL` unless `options.dryRun` is true.
    public static func clean(
        inputURL: URL,
        outputURL: URL? = nil,
        options: CleanOptions
    ) throws -> CleanResult {
        var compiledRegex: NSRegularExpression?
        if let pattern = options.regexPattern {
            do {
                compiledRegex = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            } catch {
                throw DeLinkError.invalidRegex(pattern)
            }
        }

        guard let document = PDFDocument(url: inputURL) else {
            throw DeLinkError.unreadablePDF(inputURL)
        }
        if document.isLocked {
            throw DeLinkError.encryptedPDF(inputURL)
        }

        // Precompute repeated domains if auto-detection is enabled.
        var autoDomains = Set<String>()
        if let threshold = options.autoRepeatedPageCoverage, document.pageCount > 1 {
            var pagesByDomain: [String: Set<Int>] = [:]
            for pageIndex in 0..<document.pageCount {
                guard let page = document.page(at: pageIndex) else { continue }
                for annotation in page.annotations where isLinkAnnotation(annotation) {
                    if let extURL = externalURL(from: annotation) {
                        let domain = normalizedDomain(from: extURL)
                        pagesByDomain[domain, default: []].insert(pageIndex)
                    }
                }
            }
            for (domain, pages) in pagesByDomain {
                let coverage = Double(pages.count) / Double(document.pageCount)
                if coverage >= threshold && pages.count >= 2 {
                    autoDomains.insert(domain)
                }
            }
        }

        let effectiveTargetDomains = options.targetDomains.union(autoDomains)

        func matchesText(_ text: String) -> Bool {
            let lower = text.lowercased()
            for target in effectiveTargetDomains where !target.isEmpty {
                if lower.contains(target) { return true }
            }
            if let regex = compiledRegex {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                if regex.firstMatch(in: text, options: [], range: range) != nil {
                    return true
                }
            }
            return false
        }

        var removedExternalLinks = 0
        var removedInternalLinks = 0
        var removedStamps = 0
        var preservedExternalLinks = 0
        var preservedInternalLinks = 0
        var matchedDomainsSet = Set<String>()

        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            var toRemove: [PDFAnnotation] = []

            for annotation in page.annotations {
                if isStampOrWatermarkAnnotation(annotation) {
                    let contents = annotation.contents ?? ""
                    let fieldName = annotation.fieldName ?? ""
                    let stampText = "\(contents) \(fieldName)"
                    let shouldRemoveStamp = options.removeAllStamps
                        || (options.removeMatchingStamps && !effectiveTargetDomains.isEmpty && matchesText(stampText))
                        || (options.removeMatchingStamps && compiledRegex != nil && matchesText(stampText))

                    if shouldRemoveStamp {
                        toRemove.append(annotation)
                        removedStamps += 1
                        continue
                    }
                }

                guard isLinkAnnotation(annotation) else { continue }

                if let extURL = externalURL(from: annotation) {
                    let domain = normalizedDomain(from: extURL)
                    let fullString = extURL.absoluteString
                    let shouldRemove = options.removeAllExternalLinks
                        || matchesText(fullString)
                        || matchesText(domain)

                    if shouldRemove {
                        toRemove.append(annotation)
                        removedExternalLinks += 1
                        matchedDomainsSet.insert(domain)
                    } else {
                        preservedExternalLinks += 1
                    }
                } else if isInternalLink(annotation) {
                    if !options.keepInternalLinks {
                        toRemove.append(annotation)
                        removedInternalLinks += 1
                    } else {
                        preservedInternalLinks += 1
                    }
                }
            }

            if !options.dryRun {
                for annotation in toRemove {
                    page.removeAnnotation(annotation)
                }
            }
        }

        let resolvedOutputURL: URL?
        if options.dryRun {
            resolvedOutputURL = nil
        } else {
            let destination = outputURL ?? defaultOutputURL(for: inputURL)
            if destination == inputURL {
                let tmpURL = destination.deletingLastPathComponent()
                    .appendingPathComponent(".\(UUID().uuidString)-\(destination.lastPathComponent)")
                guard document.write(to: tmpURL) else {
                    throw DeLinkError.writeFailed(destination)
                }
                do {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: tmpURL)
                } catch {
                    try? FileManager.default.removeItem(at: tmpURL)
                    throw DeLinkError.writeFailed(destination)
                }
                resolvedOutputURL = destination
            } else {
                let parent = destination.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
                guard document.write(to: destination) else {
                    throw DeLinkError.writeFailed(destination)
                }
                resolvedOutputURL = destination
            }
        }

        return CleanResult(
            inputURL: inputURL,
            outputURL: resolvedOutputURL,
            pageCount: document.pageCount,
            removedExternalLinks: removedExternalLinks,
            removedInternalLinks: removedInternalLinks,
            removedStamps: removedStamps,
            preservedExternalLinks: preservedExternalLinks,
            preservedInternalLinks: preservedInternalLinks,
            matchedDomains: matchedDomainsSet.sorted(),
            wasDryRun: options.dryRun
        )
    }

    public static func defaultOutputURL(for inputURL: URL) -> URL {
        let base = inputURL.deletingPathExtension().lastPathComponent
        let ext = inputURL.pathExtension.isEmpty ? "pdf" : inputURL.pathExtension
        return inputURL.deletingLastPathComponent()
            .appendingPathComponent("\(base)-clean.\(ext)")
    }
}
