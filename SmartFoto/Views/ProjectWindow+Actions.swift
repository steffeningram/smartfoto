import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Export (preflight, save panel, background export) and Auto Build.
extension ProjectWindow {

    // MARK: - Export Pipeline

    /// Runs preflight against the current document.
    func currentPreflightIssues() -> [PreflightIssue] {
        let project = document.project
        let interiorSpreads = project.spreads.filter { !$0.isCover }
        let assetMap: [UUID: Asset] = Dictionary(
            uniqueKeysWithValues: project.assets.map { ($0.id, $0) }
        )
        return ExportPreflight.run(
            project: project,
            interiorSpreads: interiorSpreads,
            assetMap: assetMap
        )
    }

    /// Step 1: Run preflight. If issues exist, show the soft-proof review; otherwise
    /// go straight to the save panel.
    func beginExport() {
        let issues = currentPreflightIssues()
        // Only interrupt with the review for actionable issues (warnings/errors).
        // Info-only findings (e.g. the computed spine width) don't block export.
        let needsConfirmation = issues.contains { $0.severity == .warning || $0.severity == .error }
        if needsConfirmation {
            preflightIssues = issues
            showPreflightSheet = true
        } else {
            presentSavePanel()
        }
    }

    // MARK: - Auto Build

    /// Kicks off the on-device auto-build pipeline with the chosen settings and
    /// shows the review sheet. Reuses analysis persisted at import — no re-analysis.
    func runAutoBuild(options: AutoLayoutOptions) {
        isAutoBuilding = true
        let service = AutoBuildService()
        Task {
            let suggestion = await service.buildSuggestion(for: document, options: options)
            autoBuildSuggestion = suggestion
            isAutoBuilding = false
        }
    }

    /// Applies the reviewed suggestion. Photos the user chose to include are
    /// added by re-planning with them (reusing this run's analysis), then the
    /// result is applied directly.
    func applyAutoBuild(_ suggestion: AutoBuildSuggestion, including included: Set<UUID>) {
        guard !included.isEmpty else { return applyAutoBuild(suggestion) }
        autoBuildSuggestion = nil
        isAutoBuilding = true
        var snapshot = document
        merge(suggestion.refreshedAssets, into: &snapshot.project)
        let options = (autoBuildPreferences ?? AutoBuildPreferences()).options()
        Task {
            var replanned = await AutoBuildService().buildSuggestion(for: snapshot, options: options,
                                                                     forcedIncludes: included)
            replanned.refreshedAssets = suggestion.refreshedAssets + replanned.refreshedAssets
            isAutoBuilding = false
            applyAutoBuild(replanned)
        }
    }

    /// Writes re-analysed assets back by id.
    func merge(_ refreshed: [Asset], into project: inout BookProject) {
        for asset in refreshed {
            if let i = project.assets.firstIndex(where: { $0.id == asset.id }) { project.assets[i] = asset }
        }
    }

    /// Replaces the document's spreads with the planned ones (cover preserved by
    /// the planner) and dismisses the review sheet.
    func applyAutoBuild(_ suggestion: AutoBuildSuggestion) {
        editor.perform("Auto Build") {
            document.project.spreads = suggestion.plannedSpreads
            if let autoBuildPreferences { document.project.autoBuildSettings = autoBuildPreferences }
            merge(suggestion.refreshedAssets, into: &document.project)
        }
        autoBuildSuggestion = nil
    }

    /// On-demand soft proof from the toolbar: always shows the review, even when
    /// there are no issues (so the user can confirm everything is print-ready).
    func showSoftProof() {
        preflightIssues = currentPreflightIssues()
        showPreflightSheet = true
    }

    /// Step 2: Present NSSavePanel so the user picks a destination URL.
    ///
    /// The user picks a single base file (e.g. `MyBook.pdf`). The exporter will
    /// write two files in the same directory:
    ///   • `MyBook-pages.pdf`  — interior pages (PDF/X-3, one page per interior page)
    ///   • `MyBook-cover.pdf`  — cover sheet (PDF/X-3, single wide page)
    ///
    /// This matches Blurb's upload workflow, which requires two separate PDF files.
    func presentSavePanel() {
        let panel = NSSavePanel()
        panel.title                 = "Export PDF/X-3"
        panel.message               = "Choose a location. Two files will be created: <name>-pages.pdf and <name>-cover.pdf."
        panel.nameFieldStringValue  = "\(document.project.title).pdf"
        panel.allowedContentTypes   = [.pdf]
        panel.canCreateDirectories  = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        performExport(to: url)
    }

    /// Step 3: Run the exporter for both interior pages and the cover.
    ///
    /// The user-chosen URL is used as a base name. The exporter writes:
    ///   • `<base>-pages.pdf`  — interior pages
    ///   • `<base>-cover.pdf`  — cover sheet
    ///
    /// Both files land in the same directory as the chosen URL, following Blurb's
    /// two-file upload workflow.
    ///
    /// Runs the (CPU-heavy) PDF rendering on a background queue and shows a
    /// per-page progress sheet so the window never appears frozen. The document is
    /// a value type, so the background closure works on an isolated snapshot copy;
    /// all UI state is updated back on the main queue.
    func performExport(to url: URL) {
        let dir          = url.deletingLastPathComponent()
        let baseName     = url.deletingPathExtension().lastPathComponent
        let pagesURL     = dir.appendingPathComponent("\(baseName)-pages.pdf")
        let coverURL     = dir.appendingPathComponent("\(baseName)-cover.pdf")

        let snapshot     = document   // value-type copy, safe to use off-main
        let totalPages   = snapshot.project.spreads.filter { !$0.isCover }.count * 2

        exportCompleted = 0
        exportTotal     = max(totalPages, 1)
        isExporting     = true

        DispatchQueue.global(qos: .userInitiated).async {
            var failure: String?
            do {
                try PDFExporter.export(document: snapshot, to: pagesURL) { completed, total in
                    DispatchQueue.main.async {
                        exportCompleted = completed
                        exportTotal     = max(total, 1)
                    }
                }
            } catch {
                failure = error.localizedDescription
            }

            var coverNote = ""
            var producedCoverURL: URL?
            if failure == nil {
                do {
                    try PDFExporter.exportCover(document: snapshot, to: coverURL)
                    producedCoverURL = coverURL
                    coverNote = " Cover: \(coverURL.lastPathComponent)"
                } catch PDFExportError.noCoverSpread {
                    coverNote = " (no cover spread — cover PDF skipped)"
                } catch {
                    coverNote = " Cover export failed: \(error.localizedDescription)"
                }
            }

            // Hand immutable copies to the main queue (the vars above are
            // captured by reference otherwise).
            let failureMessage = failure
            let coverResultURL = producedCoverURL
            let coverStatus = coverNote
            DispatchQueue.main.async {
                isExporting = false
                if let failure = failureMessage {
                    setStatus("Interior export failed: \(failure)")
                    let alert = NSAlert()
                    alert.messageText     = "Interior Export Failed"
                    alert.informativeText = failure
                    alert.alertStyle      = .critical
                    alert.runModal()
                    return
                }
                exportedCoverURL  = coverResultURL
                exportedPDFURL    = pagesURL
                showExportPreview = true
                setStatus("Exported \(pagesURL.lastPathComponent).\(coverStatus)")
            }
        }
    }

    /// Shows a transient status message that disappears after 4 seconds.
    func setStatus(_ message: String) {
        exportStatusMessage = message
        statusClearWork?.cancel()
        let work = DispatchWorkItem { exportStatusMessage = nil }
        statusClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }
}
