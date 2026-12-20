import SwiftUI
import UniformTypeIdentifiers
import AppKit
import DeLinkCore

final class DeLinkViewModel: ObservableObject {
    @Published var reports: [PDFScanReport] = []
    @Published var selectedDomains: Set<String> = []
    @Published var removeAllExternalLinks = false
    @Published var keepInternalLinks = true
    @Published var removeAllStamps = false
    @Published var regexPattern = ""
    @Published var isDropTargeted = false
    @Published var statusMessage = "Drop PDF files here to scan and clean watermark links locally."
    @Published var lastOutputURLs: [URL] = []

    var aggregatedDomains: [LinkDomainStat] {
        var counts: [String: Int] = [:]
        var pageSum: [String: Int] = [:]
        var totalPageSum = 0
        var samples: [String: String] = [:]

        for report in reports {
            totalPageSum += report.pageCount
            for stat in report.domainStats {
                counts[stat.domain, default: 0] += stat.linkCount
                pageSum[stat.domain, default: 0] += stat.pageCount
                if samples[stat.domain] == nil {
                    samples[stat.domain] = stat.sampleURL
                }
            }
        }

        return counts.map { domain, count in
            LinkDomainStat(
                domain: domain,
                linkCount: count,
                pageCount: pageSum[domain] ?? 0,
                totalPages: max(totalPageSum, 1),
                sampleURL: samples[domain] ?? domain
            )
        }
        .sorted {
            if $0.pageCount != $1.pageCount { return $0.pageCount > $1.pageCount }
            return $0.linkCount > $1.linkCount
        }
    }

    func clear() {
        reports.removeAll()
        selectedDomains.removeAll()
        lastOutputURLs.removeAll()
        statusMessage = "Drop PDF files here to scan and clean watermark links locally."
    }

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf]
        if panel.runModal() == .OK {
            ingest(urls: panel.urls)
        }
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        var foundURLs: [URL] = []
        let group = DispatchGroup()

        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil), url.pathExtension.lowercased() == "pdf" {
                    foundURLs.append(url)
                } else if let url = item as? URL, url.pathExtension.lowercased() == "pdf" {
                    foundURLs.append(url)
                }
            }
        }

        group.notify(queue: .main) {
            self.ingest(urls: foundURLs)
        }
        return true
    }

    func ingest(urls: [URL]) {
        var newReports: [PDFScanReport] = reports
        var autoSelected = selectedDomains
        var errors: [String] = []

        for url in urls where !newReports.contains(where: { $0.url == url }) {
            do {
                let report = try PDFEngine.scan(url: url)
                newReports.append(report)
                for stat in report.domainStats where stat.pageCoverage >= 0.5 && stat.pageCount >= 2 {
                    autoSelected.insert(stat.domain)
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        reports = newReports
        selectedDomains = autoSelected

        if !errors.isEmpty {
            statusMessage = errors.joined(separator: " | ")
        } else {
            let totalExt = reports.reduce(0) { $0 + $1.externalLinkCount }
            statusMessage = "Scanned \(reports.count) PDF(s) — found \(totalExt) external link(s). Repeated watermark domains auto-selected."
        }
    }

    func runClean(dryRun: Bool) {
        let options = CleanOptions(
            removeAllExternalLinks: removeAllExternalLinks,
            keepInternalLinks: keepInternalLinks,
            targetDomains: selectedDomains,
            regexPattern: regexPattern,
            autoRepeatedPageCoverage: nil,
            removeMatchingStamps: true,
            removeAllStamps: removeAllStamps,
            dryRun: dryRun
        )

        var removed = 0
        var outputs: [URL] = []
        var errors: [String] = []

        for report in reports {
            do {
                let result = try PDFEngine.clean(inputURL: report.url, options: options)
                removed += result.totalRemoved
                if let out = result.outputURL {
                    outputs.append(out)
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        lastOutputURLs = outputs
        if !errors.isEmpty {
            statusMessage = errors.joined(separator: " | ")
        } else if dryRun {
            statusMessage = "Dry run complete: would remove \(removed) link(s)/stamp(s) across \(reports.count) file(s)."
        } else {
            statusMessage = "Cleaned \(reports.count) PDF(s) — removed \(removed) link(s)/stamp(s)."
        }
    }
}

struct ContentView: View {
    @ObservedObject var viewModel: DeLinkViewModel

    init(viewModel: DeLinkViewModel = DeLinkViewModel()) {
        self.viewModel = viewModel
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if viewModel.reports.isEmpty {
                dropZone
            } else {
                HSplitView {
                    leftPanel
                        .frame(minWidth: 260)
                    rightPanel
                        .frame(minWidth: 320)
                }
            }

            Divider()
            footerBar
        }
        .onDrop(of: [.fileURL], isTargeted: $viewModel.isDropTargeted, perform: viewModel.handleDrop)
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("DeLinkPDF")
                    .font(.title2.bold())
                Text("100% local, lossless PDF watermark-link & stamp remover")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Add PDFs…", action: viewModel.openFilePicker)
            if !viewModel.reports.isEmpty {
                Button("Clear", action: viewModel.clear)
            }
        }
        .padding()
    }

    private var dropZone: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.badge.gearshape")
                .font(.system(size: 48))
                .foregroundStyle(viewModel.isDropTargeted ? Color.accentColor : .secondary)
            Text("Drop PDF files here")
                .font(.title3.weight(.medium))
            Text("Scans all clickable links, repeated watermark domains, and stamp annotations.\nNo uploads — runs entirely offline via Apple PDFKit.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Choose PDFs…", action: viewModel.openFilePicker)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    viewModel.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: 2, dash: [8, 6])
                )
                .padding(20)
        )
    }

    private var leftPanel: some View {
        List {
            Section("Files (\(viewModel.reports.count))") {
                ForEach(viewModel.reports) { report in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(report.url.lastPathComponent)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text("\(report.pageCount)p • \(report.externalLinkCount) ext • \(report.internalLinkCount) int • \(report.stampOrWatermarkAnnotationCount) stamp")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Detected Domains") {
                if viewModel.aggregatedDomains.isEmpty {
                    Text("No external links found.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.aggregatedDomains) { stat in
                        Toggle(isOn: Binding(
                            get: { viewModel.removeAllExternalLinks || viewModel.selectedDomains.contains(stat.domain) },
                            set: { checked in
                                if checked {
                                    viewModel.selectedDomains.insert(stat.domain)
                                } else {
                                    viewModel.selectedDomains.remove(stat.domain)
                                }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(stat.domain)
                                    .font(.subheadline)
                                    .lineLimit(1)
                                Text("\(stat.linkCount) link(s) across \(stat.pageCount)/\(stat.totalPages) pages (\(Int((stat.pageCoverage * 100).rounded()))%)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(viewModel.removeAllExternalLinks)
                    }
                }
            }
        }
    }

    private var rightPanel: some View {
        Form {
            Section("Removal Options") {
                Toggle("Remove ALL external links", isOn: $viewModel.removeAllExternalLinks)
                Toggle("Keep internal TOC / page-jump links", isOn: $viewModel.keepInternalLinks)
                Toggle("Remove all Stamp / Watermark annotations", isOn: $viewModel.removeAllStamps)
            }

            Section("Optional Regex Filter") {
                TextField("e.g. oceanofpdf|t\\.me|watermark", text: $viewModel.regexPattern)
                    .textFieldStyle(.roundedBorder)
                Text("Case-insensitive regex matched against link URLs and stamp contents.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Section("Actions") {
                HStack {
                    Button("Dry Run") { viewModel.runClean(dryRun: true) }
                    Button("Clean & Save *-clean.pdf") { viewModel.runClean(dryRun: false) }
                        .buttonStyle(.borderedProminent)
                }
                if let first = viewModel.lastOutputURLs.first {
                    Button("Reveal Output in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([first])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private var footerBar: some View {
        HStack {
            Text(viewModel.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }
}
