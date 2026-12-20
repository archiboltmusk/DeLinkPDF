import XCTest
import PDFKit
import AppKit
@testable import DeLinkCore

final class DeLinkCoreTests: XCTestCase {
    private func makeSyntheticPDF(in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("sample.pdf")
        let document = PDFDocument()
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)

        for i in 0..<4 {
            let pageData = NSMutableData()
            var mediaBox = pageRect
            guard let consumer = CGDataConsumer(data: pageData as CFMutableData),
                  let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
                XCTFail("Failed to create PDF context")
                return url
            }
            ctx.beginPDFPage(nil)
            ctx.endPDFPage()
            ctx.closePDF()

            guard let tempDoc = PDFDocument(data: pageData as Data),
                  let page = tempDoc.page(at: 0) else {
                XCTFail("Failed to extract page")
                return url
            }

            // Repeated watermark link on every page
            let watermark = PDFAnnotation(bounds: CGRect(x: 40, y: 20, width: 200, height: 24), forType: .link, withProperties: nil)
            watermark.url = URL(string: "https://www.spam-watermark.example/page/\(i)")
            page.addAnnotation(watermark)

            // Legitimate single-page citation link on page 0 only
            if i == 0 {
                let ref = PDFAnnotation(bounds: CGRect(x: 40, y: 400, width: 180, height: 24), forType: .link, withProperties: nil)
                ref.url = URL(string: "https://arxiv.org/abs/2401.00001")
                page.addAnnotation(ref)

                let stamp = PDFAnnotation(bounds: CGRect(x: 100, y: 300, width: 220, height: 40), forType: .stamp, withProperties: nil)
                stamp.contents = "Downloaded from spam-watermark.example"
                page.addAnnotation(stamp)
            }

            document.insert(page, at: i)
        }

        // Add internal page-jump link on page 0 -> page 2
        if let firstPage = document.page(at: 0), let targetPage = document.page(at: 2) {
            let internalLink = PDFAnnotation(bounds: CGRect(x: 40, y: 700, width: 150, height: 24), forType: .link, withProperties: nil)
            internalLink.destination = PDFDestination(page: targetPage, at: CGPoint(x: 0, y: 792))
            firstPage.addAnnotation(internalLink)
        }

        XCTAssertTrue(document.write(to: url))
        return url
    }

    func testScanAndAutoRemoveRepeatedWatermarkLinks() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = try makeSyntheticPDF(in: tmpDir)
        let report = try PDFEngine.scan(url: pdfURL)

        XCTAssertEqual(report.pageCount, 4)
        XCTAssertEqual(report.externalLinkCount, 5)
        XCTAssertEqual(report.internalLinkCount, 1)
        XCTAssertEqual(report.stampOrWatermarkAnnotationCount, 1)
        XCTAssertEqual(report.domainStats.first?.domain, "spam-watermark.example")
        XCTAssertEqual(report.domainStats.first?.pageCount, 4)

        let outURL = tmpDir.appendingPathComponent("cleaned.pdf")
        let result = try PDFEngine.clean(
            inputURL: pdfURL,
            outputURL: outURL,
            options: CleanOptions(
                removeAllExternalLinks: false,
                keepInternalLinks: true,
                autoRepeatedPageCoverage: 0.5,
                removeMatchingStamps: true
            )
        )

        XCTAssertEqual(result.removedExternalLinks, 4)
        XCTAssertEqual(result.preservedExternalLinks, 1)
        XCTAssertEqual(result.removedStamps, 1)
        XCTAssertEqual(result.preservedInternalLinks, 1)
        XCTAssertEqual(result.matchedDomains, ["spam-watermark.example"])

        let postReport = try PDFEngine.scan(url: outURL)
        XCTAssertEqual(postReport.externalLinkCount, 1)
        XCTAssertEqual(postReport.internalLinkCount, 1)
        XCTAssertEqual(postReport.stampOrWatermarkAnnotationCount, 0)
        XCTAssertEqual(postReport.domainStats.first?.domain, "arxiv.org")
    }

    func testRemoveAllExternalLinksKeepsInternalLinks() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = try makeSyntheticPDF(in: tmpDir)
        let outURL = tmpDir.appendingPathComponent("all-external-removed.pdf")

        let result = try PDFEngine.clean(
            inputURL: pdfURL,
            outputURL: outURL,
            options: CleanOptions(removeAllExternalLinks: true, keepInternalLinks: true)
        )

        XCTAssertEqual(result.removedExternalLinks, 5)
        XCTAssertEqual(result.preservedExternalLinks, 0)
        XCTAssertEqual(result.preservedInternalLinks, 1)
    }

    func testDryRunDoesNotWriteOutput() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pdfURL = try makeSyntheticPDF(in: tmpDir)
        let result = try PDFEngine.clean(
            inputURL: pdfURL,
            options: CleanOptions(removeAllExternalLinks: true, dryRun: true)
        )

        XCTAssertTrue(result.wasDryRun)
        XCTAssertNil(result.outputURL)
        XCTAssertEqual(result.removedExternalLinks, 5)
    }
}
