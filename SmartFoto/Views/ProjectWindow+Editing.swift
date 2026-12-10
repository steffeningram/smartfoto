import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Keyboard layout/spread switching and the selected photo's zoom and DPI.
extension ProjectWindow {

    // MARK: - Keyboard Layout Switching

    /// ↑/↓: switch the active page to the next/previous template among those that
    /// fit its current photo count (so no photo is dropped). Crops are preserved.
    func cycleTemplate(by step: Int) {
        guard let idx = selectedSpreadIndex, idx < spreads.count else { return }
        editor.perform("Change Layout") {
            let page = selectedPageSide == .left
                ? document.project.spreads[idx].leftPage
                : document.project.spreads[idx].rightPage
            let template = LayoutTemplate.cycle(
                fromID: page.templateID,
                photoCount: page.photoCount,
                by: step
            )
            switch selectedPageSide {
            case .left:  document.project.spreads[idx].leftPage.applyTemplate(template)
            case .right: document.project.spreads[idx].rightPage.applyTemplate(template)
            }
        }
    }

    /// ←/→: move the selection to the previous/next spread (clamped to range).
    func cycleSpread(by step: Int) {
        guard !spreads.isEmpty else { return }
        let current = selectedSpreadIndex ?? 0
        let next = min(max(current + step, 0), spreads.count - 1)
        if next != selectedSpreadIndex {
            selectedSpreadIndex = next
        }
    }

    // MARK: - Selected Photo (zoom)

    /// Resolves the selected frame's location within the current spread, searching
    /// both pages so it stays correct regardless of `selectedPageSide`.
    var selectedFrameLocation: (side: PageSide, index: Int)? {
        guard let frameID = selectedFrameID,
              let idx = selectedSpreadIndex, idx < spreads.count else { return nil }
        let spread = document.project.spreads[idx]
        if let i = spread.leftPage.frames.firstIndex(where: { $0.id == frameID }) {
            return (.left, i)
        }
        if let i = spread.rightPage.frames.firstIndex(where: { $0.id == frameID }) {
            return (.right, i)
        }
        return nil
    }

    /// A bounds-checked binding into the selected frame, or `nil` if none is selected.
    var selectedFrameBinding: Binding<PhotoFrame>? {
        guard let idx = selectedSpreadIndex, idx < spreads.count,
              let loc = selectedFrameLocation else { return nil }
        return Binding(
            get: {
                guard idx < document.project.spreads.count else {
                    return PhotoFrame.makeEmpty(slotIndex: loc.index)
                }
                let s = document.project.spreads[idx]
                let frames = loc.side == .left ? s.leftPage.frames : s.rightPage.frames
                guard loc.index < frames.count else {
                    return PhotoFrame.makeEmpty(slotIndex: loc.index)
                }
                return frames[loc.index]
            },
            set: { newValue in
                guard idx < document.project.spreads.count else { return }
                switch loc.side {
                case .left:
                    guard loc.index < document.project.spreads[idx].leftPage.frames.count else { return }
                    document.project.spreads[idx].leftPage.frames[loc.index] = newValue
                case .right:
                    guard loc.index < document.project.spreads[idx].rightPage.frames.count else { return }
                    document.project.spreads[idx].rightPage.frames[loc.index] = newValue
                }
            }
        )
    }

    /// The selected frame's source image pixel size, if it has an assigned asset.
    var selectedFrameImagePixelSize: CGSize? {
        guard let frame = selectedFrameBinding?.wrappedValue,
              let assetID = frame.assetID,
              let asset = document.project.assets.first(where: { $0.id == assetID })
        else { return nil }
        return CGSize(width: CGFloat(asset.pixelWidth), height: CGFloat(asset.pixelHeight))
    }

    /// Aspect ratio (w/h) of the selected frame's slot, used to clamp zoom offsets.
    var selectedFrameAspect: CGFloat? {
        guard let idx = selectedSpreadIndex, idx < spreads.count,
              let loc = selectedFrameLocation else { return nil }
        let page = loc.side == .left
            ? document.project.spreads[idx].leftPage
            : document.project.spreads[idx].rightPage
        guard loc.index < page.frames.count else { return nil }
        let slot = page.frames[loc.index].slotIndex
        guard let r = page.normalizedSlotRect(slot, spacing: document.project.spacing) else { return nil }
        let trim = document.project.spec.trimSize
        let w = r.width  * trim.width
        let h = r.height * trim.height
        guard w > 0, h > 0 else { return nil }
        return CGFloat(w / h)
    }

    /// A `Binding<Double>` for the selected frame's zoom (`transform.scale`). On set
    /// it clamps via `CanvasGeometry.clampedZoomTransform` so coverage/offset stay
    /// valid (frame size is supplied as an aspect-only proxy, which is all the
    /// clamp math needs).
    var selectedFrameScaleBinding: Binding<Double>? {
        guard let frameBinding = selectedFrameBinding,
              frameBinding.wrappedValue.assetID != nil else { return nil }
        let imgSize = selectedFrameImagePixelSize ?? CGSize(width: 1, height: 1)
        let aspect = selectedFrameAspect ?? 1
        let frameProxy = CGSize(width: max(aspect, 0.01), height: 1)
        return Binding(
            get: { frameBinding.wrappedValue.transform.scale },
            set: { newScale in
                var t = frameBinding.wrappedValue.transform
                t.scale = newScale
                frameBinding.wrappedValue.transform = CanvasGeometry.clampedZoomTransform(
                    t, imagePixelSize: imgSize, frameSize: frameProxy
                )
            }
        )
    }

    /// Effective DPI of the selected photo at its current crop/zoom, for the info row.
    var selectedFrameEffectiveDPI: Double? {
        guard let frame = selectedFrameBinding?.wrappedValue,
              let assetID = frame.assetID,
              let asset = document.project.assets.first(where: { $0.id == assetID }),
              let idx = selectedSpreadIndex, idx < spreads.count,
              let loc = selectedFrameLocation else { return nil }
        let page = loc.side == .left
            ? document.project.spreads[idx].leftPage
            : document.project.spreads[idx].rightPage
        guard loc.index < page.frames.count else { return nil }
        let slot = page.frames[loc.index].slotIndex
        guard let r = page.normalizedSlotRect(slot, spacing: document.project.spacing) else { return nil }
        let trim = document.project.spec.trimSize
        return ExportPreflight.effectiveDPI(
            frame: frame,
            asset: asset,
            frameWidthInches: r.width * trim.width,
            frameHeightInches: r.height * trim.height
        )
    }

    /// Resets the selected frame to aspect-fill (no zoom/pan).
    func resetSelectedFrameZoom() {
        editor.perform("Reset Crop") {
            selectedFrameBinding?.wrappedValue.transform = .identity
        }
    }

    /// Applies a scroll-wheel delta to the selected photo's zoom. The binding's
    /// setter re-clamps coverage/offset; we cap the maximum here. Coalesces a
    /// burst of wheel ticks into a single undo step via a trailing debounce
    /// that ends the interaction after the wheel goes idle.
    func applyScrollZoom(_ delta: CGFloat) {
        guard let scaleBinding = selectedFrameScaleBinding else { return }
        editor.beginInteraction("Zoom Photo")
        let range = SelectedPhotoInspector.defaultZoomRange
        let factor = 1.0 + Double(delta) * 0.01
        let proposed = scaleBinding.wrappedValue * factor
        scaleBinding.wrappedValue = min(max(proposed, range.lowerBound), range.upperBound)

        scrollZoomEndWork?.cancel()
        let work = DispatchWorkItem { editor.endInteraction() }
        scrollZoomEndWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}
