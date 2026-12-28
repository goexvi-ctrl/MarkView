import AppKit
import WebKit

// Print and Export as PDF. Both are WebKit's print operation, which breaks the
// document into pages; an export saves them instead of sending them to a
// printer. print.js and the print part of theme.css prepare the page.
extension MarkdownWebViewController {

    /// Shows the print panel for what the window shows, or, with `file`, writes
    /// it there as a PDF. `landscape` is only the initial choice in the panel.
    func startPrinting(landscape: Bool = false, savingTo file: URL? = nil,
                       completion: @escaping (Bool) -> Void = { _ in }) {
        guard !isPrinting, let window = view.window else { return }
        isPrinting = true
        // The body of an async function; the page is ready when it returns.
        webView.callAsyncJavaScript("await preparePrint()", in: nil, in: .page) { [weak self] _ in
            guard let self else { return }
            let operation = self.webView.printOperation(with: Self.printInfo(landscape: landscape, savingTo: file))
            operation.jobTitle = self.document.displayTitle
            operation.showsPrintPanel = file == nil
            operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
            operation.view?.frame = self.webView.bounds  // it is empty otherwise, and so are the pages
            self.printingEnded = completion
            // run() would block the main thread, which WebKit needs to print.
            operation.runModal(for: window, delegate: self,
                               didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
        }
    }

    private static func printInfo(landscape: Bool, savingTo file: URL?) -> NSPrintInfo {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        if landscape { info.orientation = .landscape }
        info.topMargin = 54
        info.bottomMargin = 54
        info.leftMargin = 54
        info.rightMargin = 54
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        if let file {
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
        }
        return info
    }

    @objc private func printOperationDidRun(
        _ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?
    ) {
        webView.evaluateJavaScript("finishPrint()", completionHandler: nil)
        isPrinting = false
        let completion = printingEnded, postponed = postponedByPrinting
        printingEnded = nil
        postponedByPrinting = nil
        completion?(success)
        postponed?()
    }

    /// Runs `work` now or, so that the pages do not change under the print
    /// panel, when printing has ended. Only the last such work is kept.
    func whenNotPrinting(_ work: @escaping () -> Void) {
        if isPrinting { postponedByPrinting = work } else { work() }
    }
}
