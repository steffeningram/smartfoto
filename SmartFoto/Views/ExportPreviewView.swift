import PDFKit
import SwiftUI

// MARK: - ExportPreviewView
//
// A lightweight SwiftUI sheet that wraps PDFKit's PDFView to preview the
// exported PDF immediately after export completes.
//
// Usage:
//   .sheet(isPresented: $showPreview) {
//       ExportPreviewView(pdfURL: exportedURL)
//   }

struct ExportPreviewView: View {

    /// URL of the exported PDF file on disk.
    let pdfURL: URL

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack {
                Text("Export Preview")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
            .background(Color(NSColor.windowBackgroundColor))

            Divider()

            // PDF viewer
            PDFKitView(url: pdfURL)
                .frame(minWidth: 600, minHeight: 700)
        }
        .frame(minWidth: 640, minHeight: 760)
    }
}

// MARK: - PDFKitView

/// `NSViewRepresentable` wrapper around `PDFView` (PDFKit).
///
/// Displays a PDF document from a URL. The view is configured for a typical
/// print-preview experience: two-up display is disabled, pages are centred,
/// and scaling auto-fits to the window.
struct PDFKitView: NSViewRepresentable {

    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales        = true
        pdfView.displayMode       = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        if let doc = PDFDocument(url: url) {
            pdfView.document = doc
            if let firstPage = doc.page(at: 0) {
                pdfView.go(to: firstPage)
            }
        }
        return pdfView
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        // URL is immutable after creation; no update needed.
    }
}
