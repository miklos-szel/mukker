import AppKit

/// Captures content taller than the screen by auto-scrolling the region under the
/// selection and stitching the frames. There is no native scrolling-capture API,
/// so this synthesizes scroll-wheel events (needs Accessibility) and matches frame
/// overlap with `ImageStitcher`.
@MainActor
final class ScrollingCaptureService {
    static let shared = ScrollingCaptureService()

    /// Delivers the stitched image and its source scale (pixels per point).
    var onComplete: ((CGImage, CGFloat) -> Void)?

    private let overlay = SelectionOverlayController()
    private(set) var isCapturing = false
    private var finishRequested = false

    /// Hard caps so a runaway page can't loop forever.
    private let maxIterations = 400

    func capture() {
        guard !isCapturing, !CaptureCoordinator.shared.isCapturing else { return }
        guard PermissionsService.shared.ensureScreenRecording() else { return }
        guard PermissionsService.shared.ensureAccessibility(
            reason: "Scrolling capture needs Accessibility access to scroll the target automatically."
        ) else { return }

        isCapturing = true
        Task { [weak self] in
            guard let self else { return }
            do {
                let captures = try await ScreenCaptureService.shared.captureAllDisplays()
                overlay.present(captures: captures, activateApp: false) { [weak self] result in
                    guard let self else { return }
                    guard let (capture, pixelRect) = result, pixelRect.width > 8, pixelRect.height > 8 else {
                        self.isCapturing = false
                        return
                    }
                    self.startScrolling(capture: capture, pixelRect: pixelRect)
                }
            } catch {
                Log.capture.error("scrolling capture setup failed: \(error.localizedDescription, privacy: .public)")
                isCapturing = false
            }
        }
    }

    private func startScrolling(capture: DisplayCapture, pixelRect: CGRect) {
        let scale = capture.scale
        let displayID = capture.displayID
        let screenFrame = capture.screen.visibleFrame
        let displayFrame = capture.screen.frame
        let clippedRect = pixelRect.intersection(CGRect(x: 0, y: 0,
                                                        width: capture.image.width, height: capture.image.height))
        guard !clippedRect.isEmpty else {
            isCapturing = false
            return
        }
        let settings = CaptureSettings.shared
        let limit = ImageStitcher.heightLimit(width: Int(clippedRect.width), requestedHeight: settings.scrollMaxHeight)
        // Use the frozen frame for the top band and release the full display
        // image before scrolling. Cap the first strip before copying it.
        let firstHeight = ImageStitcher.rowsToAppend(Int(clippedRect.height), currentHeight: 0, heightLimit: limit)
        let firstRect = CGRect(x: clippedRect.minX, y: clippedRect.minY, width: clippedRect.width,
                               height: CGFloat(firstHeight))
        guard firstHeight > 0, let crop = capture.image.cropping(to: firstRect),
              let firstFrame = ImageStitcher.copyRows(0..<firstHeight, from: crop) else {
            Log.capture.error("scrolling capture: could not crop the initial frame")
            isCapturing = false
            return
        }
        let region = CGRect(x: clippedRect.minX / scale, y: clippedRect.minY / scale,
                            width: clippedRect.width / scale, height: clippedRect.height / scale)
        let delay = settings.scrollSettleDelay
        Task {
            let image = await run(firstFrame: firstFrame, limit: limit, region: region, displayID: displayID,
                                  displayFrame: displayFrame, visibleFrame: screenFrame, delay: delay)
            isCapturing = false
            if let image { onComplete?(image, scale) }
        }
    }

    private func run(firstFrame: CGImage, limit: Int, region: CGRect, displayID: CGDirectDisplayID,
                     displayFrame: CGRect, visibleFrame: CGRect, delay: TimeInterval) async -> CGImage? {
        let pixelWidth = firstFrame.width
        let pixelHeight = firstFrame.height
        guard pixelHeight < limit else { return firstFrame }

        finishRequested = false
        let handleEscape: (NSEvent) -> Bool = { [weak self] event in
            guard event.keyCode == 53 else { return false }
            MainActor.assumeIsolated { self?.finishRequested = true }
            return true
        }
        let monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { _ = handleEscape($0) },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { handleEscape($0) ? nil : $0 }
        ].compactMap { $0 }
        defer { monitors.forEach(NSEvent.removeMonitor) }

        let desktopRegion = CGRect(x: displayFrame.minX + region.minX, y: displayFrame.maxY - region.maxY,
                                   width: region.width, height: region.height)
        let progress = ScrollingCaptureProgress(visibleFrame: visibleFrame, avoiding: desktopRegion)
        defer { progress.orderOut(nil) }
        progress.update(height: pixelHeight, limit: limit)
        let overlaps = progress.frame.intersects(desktopRegion)
        // Keep the panel ordered in so ScreenCaptureKit can discover its ID.
        if overlaps { progress.alphaValue = 0 }
        progress.orderFrontRegardless()

        var candidate: ScreenCaptureService.RegionCapturer?
        if overlaps {
            let window = CGWindowID(progress.windowNumber)
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(50)) }
                guard !finishRequested else { return firstFrame }
                if let filtered = try? await ScreenCaptureService.shared.regionCapturer(
                    displayID: displayID, excludingWindow: window) {
                    candidate = filtered
                    progress.alphaValue = 1
                    break
                }
            }
            if candidate == nil { progress.orderOut(nil) }
        }
        if candidate == nil {
            candidate = try? await ScreenCaptureService.shared.regionCapturer(displayID: displayID)
        }
        guard let capturer = candidate else {
            Log.capture.error("scrolling capture: could not build region capturer")
            return firstFrame
        }

        var previousSignatures = await Task.detached(priority: .userInitiated) {
            ImageStitcher.rowSignatures(firstFrame)
        }.value
        guard !finishRequested, !previousSignatures.isEmpty else { return firstFrame }

        let savedCursor = CGEvent(source: nil)?.location
        let bounds = CGDisplayBounds(displayID)
        let cursor = CGPoint(x: bounds.minX + region.midX, y: bounds.minY + region.midY)
        CGWarpMouseCursorPosition(cursor)
        func cursorIsOverTarget() -> Bool {
            guard let position = CGEvent(source: nil)?.location else { return false }
            return abs(position.x - cursor.x) <= 2 && abs(position.y - cursor.y) <= 2
        }
        defer {
            if let savedCursor, cursorIsOverTarget() { CGWarpMouseCursorPosition(savedCursor) }
        }

        let stepPoints = max(1, Int(region.height * 0.8))
        let settleDelay = delay.isFinite ? min(max(0.05, delay), 0.30) : 0.15
        var strips = [firstFrame]
        var totalHeight = pixelHeight
        var staleCount = 0

        for _ in 0..<maxIterations {
            guard !finishRequested, cursorIsOverTarget() else { break }
            postScroll(byPoints: -stepPoints)
            try? await Task.sleep(for: .seconds(settleDelay))

            guard !finishRequested, cursorIsOverTarget(),
                  let frame = try? await capturer.capture(sourceRect: region,
                                                         pixelSize: CGSize(width: pixelWidth, height: pixelHeight)),
                  frame.width == pixelWidth, frame.height == pixelHeight else { break }

            let baseSigs = previousSignatures
            let remainingHeight = limit - totalHeight
            let (signatures, advanced, strip) = await Task.detached(priority: .userInitiated) {
                let sigs = ImageStitcher.rowSignatures(frame)
                let dist = ImageStitcher.scrollDistance(base: baseSigs, next: sigs, maxStep: pixelHeight)
                let count = ImageStitcher.rowsToAppend(dist, currentHeight: 0, heightLimit: remainingHeight)
                let start = pixelHeight - dist
                let strip = dist > 1 ? ImageStitcher.copyRows(start..<(start + count), from: frame) : nil
                return (sigs, dist, strip)
            }.value
            guard !finishRequested, cursorIsOverTarget() else { break }
            if advanced <= 1 {
                staleCount += 1
                if staleCount >= 2 { break }   // bottom reached
                continue
            }
            guard let strip else { break }
            staleCount = 0
            strips.append(strip)
            totalHeight += strip.height
            previousSignatures = signatures
            progress.update(height: totalHeight, limit: limit)

            if totalHeight == limit { break }
        }

        if strips.count == 1 { return firstFrame }
        progress.finishing(height: totalHeight)
        let finalStrips = strips
        let stitched = await Task.detached(priority: .userInitiated) {
            ImageStitcher.verticalStack(finalStrips, width: pixelWidth)
        }.value
        guard let stitched else {
            Log.capture.error("scrolling capture: nothing to stitch")
            return firstFrame
        }
        Log.capture.info("scrolling capture stitched \(stitched.width)×\(stitched.height)px from \(strips.count) frames")
        return stitched
    }

    /// Post a vertical scroll-wheel event at the current cursor. Negative scrolls
    /// the content downward (revealing lower content).
    private func postScroll(byPoints points: Int) {
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                  wheelCount: 1, wheel1: Int32(points), wheel2: 0, wheel3: 0) else { return }
        event.post(tap: .cghidEventTap)
    }
}

/// A click-through status panel. Prefer a corner outside the selection so
/// ScreenCaptureKit only needs to exclude the panel for near-fullscreen regions.
private final class ScrollingCaptureProgress: NSPanel {
    private let label = NSTextField(labelWithString: "")

    private static let width: CGFloat = 300
    private static let height: CGFloat = 36
    private static let inset: CGFloat = 8

    // Keep the work before `super.init` to a single call: computing the frame
    // inline (array + closure) crashed Xcode 26.6's optimizer (CopyPropagation)
    // in the Release build.
    init(visibleFrame: CGRect, avoiding region: CGRect) {
        super.init(contentRect: Self.panelFrame(visibleFrame: visibleFrame, avoiding: region),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        hasShadow = false
        animationBehavior = .none
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        backgroundColor = .windowBackgroundColor

        let inset = Self.inset
        label.frame = CGRect(x: inset, y: 10, width: Self.width - 2 * inset, height: 18)
        label.alignment = .center
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        contentView?.addSubview(label)
    }

    private static func panelFrame(visibleFrame: CGRect, avoiding region: CGRect) -> CGRect {
        let corners = [
            CGPoint(x: visibleFrame.midX - width / 2, y: visibleFrame.minY + inset),
            CGPoint(x: visibleFrame.minX + inset, y: visibleFrame.minY + inset),
            CGPoint(x: visibleFrame.maxX - width - inset, y: visibleFrame.minY + inset),
            CGPoint(x: visibleFrame.minX + inset, y: visibleFrame.maxY - height - inset),
            CGPoint(x: visibleFrame.maxX - width - inset, y: visibleFrame.maxY - height - inset)
        ]
        let frames = corners.map { CGRect(origin: $0, size: CGSize(width: width, height: height)) }
        return frames.first { !$0.intersects(region) } ?? frames[0]
    }

    func update(height: Int, limit: Int) {
        label.stringValue = "\(height.formatted()) / \(limit.formatted()) px  •  Esc to finish"
    }

    func finishing(height: Int) {
        label.stringValue = "Stitching \(height.formatted()) px…"
    }
}
