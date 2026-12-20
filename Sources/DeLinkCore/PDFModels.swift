import Foundation

public struct LinkDomainStat: Identifiable, Hashable, Sendable {
    public var id: String { domain }
    public let domain: String
    public let linkCount: Int
    public let pageCount: Int
    public let totalPages: Int
    public let sampleURL: String

    public var pageCoverage: Double {
        guard totalPages > 0 else { return 0 }
        return Double(pageCount) / Double(totalPages)
    }

    public init(domain: String, linkCount: Int, pageCount: Int, totalPages: Int, sampleURL: String) {
        self.domain = domain
        self.linkCount = linkCount
        self.pageCount = pageCount
        self.totalPages = totalPages
        self.sampleURL = sampleURL
    }
}

public struct PDFScanReport: Identifiable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let pageCount: Int
    public let externalLinkCount: Int
    public let internalLinkCount: Int
    public let stampOrWatermarkAnnotationCount: Int
    public let domainStats: [LinkDomainStat]

    public init(
        url: URL,
        pageCount: Int,
        externalLinkCount: Int,
        internalLinkCount: Int,
        stampOrWatermarkAnnotationCount: Int,
        domainStats: [LinkDomainStat]
    ) {
        self.url = url
        self.pageCount = pageCount
        self.externalLinkCount = externalLinkCount
        self.internalLinkCount = internalLinkCount
        self.stampOrWatermarkAnnotationCount = stampOrWatermarkAnnotationCount
        self.domainStats = domainStats
    }
}

public struct CleanOptions: Sendable {
    /// Strip every external URI link annotation across all pages.
    public var removeAllExternalLinks: Bool
    /// Preserve internal document navigation links (table of contents / page jumps).
    public var keepInternalLinks: Bool
    /// Specific domains or host substrings to remove (case-insensitive). Ignored if `removeAllExternalLinks` is true.
    public var targetDomains: Set<String>
    /// Optional regex matched against link URLs and annotation contents.
    public var regexPattern: String?
    /// Automatically remove external domains appearing on at least this fraction of pages (0.0...1.0). Nil disables auto-detection.
    public var autoRepeatedPageCoverage: Double?
    /// Remove Stamp / Watermark annotations whose contents match target domains/regex or appear repeatedly.
    public var removeMatchingStamps: Bool
    /// Remove all Stamp and Watermark annotations unconditionally.
    public var removeAllStamps: Bool
    /// Preview changes without writing any output file.
    public var dryRun: Bool

    public init(
        removeAllExternalLinks: Bool = false,
        keepInternalLinks: Bool = true,
        targetDomains: Set<String> = [],
        regexPattern: String? = nil,
        autoRepeatedPageCoverage: Double? = nil,
        removeMatchingStamps: Bool = true,
        removeAllStamps: Bool = false,
        dryRun: Bool = false
    ) {
        self.removeAllExternalLinks = removeAllExternalLinks
        self.keepInternalLinks = keepInternalLinks
        self.targetDomains = Set(targetDomains.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        self.regexPattern = regexPattern?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? regexPattern : nil
        self.autoRepeatedPageCoverage = autoRepeatedPageCoverage
        self.removeMatchingStamps = removeMatchingStamps
        self.removeAllStamps = removeAllStamps
        self.dryRun = dryRun
    }
}

public struct CleanResult: Sendable {
    public let inputURL: URL
    public let outputURL: URL?
    public let pageCount: Int
    public let removedExternalLinks: Int
    public let removedInternalLinks: Int
    public let removedStamps: Int
    public let preservedExternalLinks: Int
    public let preservedInternalLinks: Int
    public let matchedDomains: [String]
    public let wasDryRun: Bool

    public var totalRemoved: Int {
        removedExternalLinks + removedInternalLinks + removedStamps
    }
}

public enum DeLinkError: LocalizedError {
    case unreadablePDF(URL)
    case encryptedPDF(URL)
    case invalidRegex(String)
    case writeFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .unreadablePDF(let url):
            return "Could not open PDF: \(url.lastPathComponent)"
        case .encryptedPDF(let url):
            return "PDF is password-protected or locked: \(url.lastPathComponent)"
        case .invalidRegex(let pattern):
            return "Invalid regular expression pattern: \(pattern)"
        case .writeFailed(let url):
            return "Failed to save cleaned PDF to: \(url.path)"
        }
    }
}
