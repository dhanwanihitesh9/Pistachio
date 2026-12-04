import UIKit

/// Prints the HTML monthly report to an A4 PDF in the temporary directory.
@MainActor
enum ReportPDF {
    static func make(store: LedgerStore, month: String) throws -> URL {
        guard let household = store.household else { throw SyncError.unreadable }
        let input = ReportBuilder.Input(
            household: household, month: month, expenses: store.snapshot?.expenses ?? [],
            settlements: store.snapshot?.settlements ?? [], accounts: store.snapshot?.accounts ?? [],
            insight: store.insights.first { $0.monthKey == month })
        let html = ReportBuilder.html(input)

        let formatter = UIMarkupTextPrintFormatter(markupText: html)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // A4 in points
        let printable = page.insetBy(dx: 36, dy: 40)
        renderer.setValue(NSValue(cgRect: page), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: printable), forKey: "printableRect")

        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, page, [kCGPDFContextTitle as String: "\(household.name) – \(MonthKey.title(month))"])
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: renderer.numberOfPages))
        for i in 0..<renderer.numberOfPages {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: i, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()

        let safeName = household.name.filter { $0.isLetter || $0.isNumber }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName.isEmpty ? "Household" : safeName)-report-\(month).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }
}
