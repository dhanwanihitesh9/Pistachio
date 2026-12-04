import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision

enum StatementFileError: LocalizedError {
    case unreadable
    case passwordRequired
    case wrongPassword
    case noText

    var errorDescription: String? {
        switch self {
        case .unreadable: return "This file couldn't be opened."
        case .passwordRequired: return "This statement is password protected."
        case .wrongPassword: return "That password didn't unlock the statement."
        case .noText: return "No text could be read from this file."
        }
    }
}

/// Turns a statement file into plain text on the device. Text PDFs are read directly;
/// scanned PDFs and images go through on-device OCR (Vision). Nothing is uploaded here.
enum StatementTextExtractor {
    static func extract(from url: URL, password: String? = nil) async throws -> String {
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        if type?.conforms(to: .pdf) == true {
            return try await extractPDF(url, password: password)
        }
        if type?.conforms(to: .image) == true {
            guard let image = UIImage(contentsOfFile: url.path)?.cgImage else { throw StatementFileError.unreadable }
            let text = try await ocr(image)
            guard !text.isEmpty else { throw StatementFileError.noText }
            return text
        }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              !text.isEmpty else { throw StatementFileError.noText }
        return text
    }

    static func isCSV(_ url: URL) -> Bool {
        ["csv", "tsv"].contains(url.pathExtension.lowercased())
    }

    private static func extractPDF(_ url: URL, password: String?) async throws -> String {
        guard let document = PDFDocument(url: url) else { throw StatementFileError.unreadable }
        if document.isLocked {
            guard let password, !password.isEmpty else { throw StatementFileError.passwordRequired }
            guard document.unlock(withPassword: password) else { throw StatementFileError.wrongPassword }
        }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            if let text = page.string, text.trimmingCharacters(in: .whitespacesAndNewlines).count > 40 {
                pages.append(text)
            } else if let image = render(page) {
                pages.append(try await ocr(image))
            }
        }
        let text = pages.joined(separator: "\n\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw StatementFileError.noText }
        return text
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let scale: CGFloat = 2
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.cgContext.translateBy(x: 0, y: size.height)
            ctx.cgContext.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: ctx.cgContext)
        }
        return image.cgImage
    }

    private static func ocr(_ image: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? [])
                .sorted { a, b in
                    // Top to bottom, then left to right, so table rows stay on one line.
                    abs(a.boundingBox.midY - b.boundingBox.midY) > 0.01
                        ? a.boundingBox.midY > b.boundingBox.midY
                        : a.boundingBox.minX < b.boundingBox.minX
                }
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        }.value
    }
}
