import SwiftUI

// MARK: - SelectedPhotoInspector

/// Right-panel section shown when a placed photo is selected. Controls belong on
/// the right with the other settings; this hosts the zoom control (the same crop
/// can also be adjusted by scroll-wheel / pinch directly on the canvas).
struct SelectedPhotoInspector: View {

    /// The selected frame's zoom (`transform.scale`); the binding clamps on set.
    @Binding var scale: Double
    /// Allowed zoom range (1.0 == aspect-fill).
    let zoomRange: ClosedRange<Double>
    /// Effective DPI of the photo at the current crop/zoom (nil if unknown).
    let effectiveDPI: Double?
    /// Resets the crop to aspect-fill.
    let onReset: () -> Void
    /// Called with `true` when a slider drag begins and `false` when it ends, so
    /// the drag can be recorded as a single undo step.
    var onEditingChanged: (Bool) -> Void = { _ in }

    static let defaultZoomRange: ClosedRange<Double> = 1.0...4.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Selected Photo")
                .font(.headline)

            HStack(spacing: 8) {
                Image(systemName: "minus.magnifyingglass")
                    .foregroundStyle(.secondary)
                Slider(value: $scale, in: zoomRange, onEditingChanged: onEditingChanged)
                Image(systemName: "plus.magnifyingglass")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("Zoom \(Int((scale * 100).rounded()))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Fit", action: onReset)
                    .controlSize(.small)
            }

            if let dpi = effectiveDPI {
                Label {
                    Text("\(Int(dpi.rounded())) DPI")
                        .font(.caption)
                } icon: {
                    Image(systemName: dpi < 300 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                }
                .foregroundStyle(dpi < 300 ? .orange : .secondary)
                .help(dpi < 300
                      ? "Below the recommended 300 DPI at this crop — zoom out or use a higher-resolution photo."
                      : "Resolution is sufficient for print at this crop.")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
