import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One display measurement for the window, shader, capture crop and hover regions.
struct NotchGeometry: Equatable {
    let displayFrame: CGRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let centerX: CGFloat
    let hasHardwareNotch: Bool

    init(displayFrame: CGRect, topInset: CGFloat, leftArea: CGRect?, rightArea: CGRect?) {
        self.displayFrame = displayFrame
        if let left = leftArea, let right = rightArea, !left.isEmpty, !right.isEmpty,
           topInset > 0, topInset < displayFrame.height,
           left.maxX > displayFrame.minX, right.minX < displayFrame.maxX, left.maxX < right.minX {
            notchWidth = right.minX - left.maxX
            notchHeight = topInset
            centerX = (left.maxX + right.minX) / 2
            hasHardwareNotch = true
        } else {
            notchWidth = min(200, displayFrame.width / 2)
            notchHeight = min(32, displayFrame.height)
            centerX = displayFrame.midX
            hasHardwareNotch = false
        }
    }

    private var centeredWidth: CGFloat {
        2 * min(centerX - displayFrame.minX, displayFrame.maxX - centerX)
    }

    var shoulderWidth: CGFloat { min(51, (centeredWidth - notchWidth) / 2) }
    var glassWidth: CGFloat { notchWidth + 2 * shoulderWidth }
    var notchRimWidth: CGFloat { min(notchWidth + 2, glassWidth) }
    var notchRadius: CGFloat { min(12, notchHeight * 10 / 32, notchWidth / 2) }
    var slotCenter: CGFloat { (notchWidth + shoulderWidth) / 2 }
    var artworkSize: CGFloat {
        min(notchHeight - min(10, notchHeight / 3), shoulderWidth - min(10, shoulderWidth / 2))
    }

    var renderWidth: CGFloat { min(centeredWidth, glassWidth + 64) }
    var windowSize: CGSize { windowFrame.size }
    var contentCenterOffset: CGFloat { centerX - windowFrame.midX }
    var glassBand: CGFloat { min(windowSize.height, max(130, notchHeight + 96)) }

    var windowFrame: CGRect {
        let width = min(centeredWidth, max(720, renderWidth))
        let height = min(displayFrame.height, max(300, notchHeight + 130))
        // AppKit places panels on whole points, even when the cutout midpoint is fractional.
        return CGRect(x: centerX - width / 2, y: displayFrame.maxY - height, width: width, height: height).integral
    }

    /// ScreenCaptureKit uses display-local coordinates with the origin at the top left.
    var captureRect: CGRect {
        CGRect(x: centerX - displayFrame.minX - renderWidth / 2, y: 0,
               width: renderWidth, height: glassBand)
    }

    var hoverFrame: CGRect {
        let height = min(windowSize.height, notchHeight + 50)
        return CGRect(x: centerX - glassWidth / 2, y: displayFrame.maxY - height,
                      width: glassWidth, height: height)
    }

    var artworkFrame: CGRect { artworkFrame(centeredAt: centerX - slotCenter) }
    var rightSlotFrame: CGRect { artworkFrame(centeredAt: centerX + slotCenter) }

    private func artworkFrame(centeredAt x: CGFloat) -> CGRect {
        CGRect(x: x - artworkSize / 2, y: displayFrame.maxY - (notchHeight + artworkSize) / 2,
               width: artworkSize, height: artworkSize)
    }
}
