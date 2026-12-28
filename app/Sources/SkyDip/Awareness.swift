import AppKit
import MiniSkydiveKit

/// The active speech/task loop supplies AX samples. There is no background
/// capture timer. Keep one window image and an expiring history of text changes.
@MainActor
final class SkyAwareness {
    private struct Sample: Sendable {
        let frame: Captured
        let thumbnail: [UInt8]
        let text: [String]
        // Regions are usable for targeting only on the exact frame OCR examined.
        let regions: [(String, CGRect)]?
        let sampling: SkyDipSampling
    }

    private var target: SkyDipTarget?
    private var imagesEnabled = false
    private var scene = SkyDipScene()
    private var last: Sample?
    private var work: Task<Sample, Error>?
    private var cleanup: Task<Void, Never>?
    private var generation = 0

    func reset() {
        generation &+= 1
        work?.cancel()
        work = nil
        cleanup?.cancel()
        cleanup = nil
        imagesEnabled = false
        target = nil
        last = nil
        scene = SkyDipScene()
    }

    private func renew() {
        cleanup?.cancel()
        cleanup = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(SkyDipScene.lifetime))
                try Task.checkCancellation()
                self?.reset()
            } catch { }
        }
    }

    private func valid(_ expected: SkyDipTarget) -> Bool {
        guard expected == target else { return false }
        guard SkyVision.allowed(expected), !imagesEnabled || CGPreflightScreenCaptureAccess() else {
            reset()
            return false
        }
        return true
    }

    func context(for target: SkyDipTarget) -> String {
        guard valid(target) else { return "" }
        return scene.context(for: target, now: ProcessInfo.processInfo.systemUptime, includeCurrent: false)
    }

    func latest(for target: SkyDipTarget, age: TimeInterval) -> Captured? {
        guard valid(target), let frame = last?.frame, frame.source == target else { return nil }
        let elapsed = ProcessInfo.processInfo.systemUptime - frame.capturedAt
        guard elapsed >= 0, elapsed <= min(age, SkyDipScene.lifetime) else { return nil }
        return frame
    }

    func regions(for frame: Captured) throws -> [(String, CGRect)] {
        guard valid(frame.source), let last, last.frame.image === frame.image,
              last.frame.windowID == frame.windowID, let regions = last.regions else { throw SkyDipBlock.changed }
        return regions
    }

    func record(_ view: SkyDipView, images: Bool, force: Bool = false) async throws -> [String] {
        try Task.checkCancellation()
        if target != view.target || imagesEnabled != images {
            reset()
            target = view.target
            imagesEnabled = images
        }
        if images && !CGPreflightScreenCaptureAccess() {
            reset()
            throw SkyError("Window images require Screen Recording access.")
        }
        guard valid(view.target) else { throw SkyDipBlock.changed }
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= view.time, now - view.time < 1 else { throw SkyDipBlock.changed }
        renew()
        guard images else {
            scene.observe(view, text: [])
            return []
        }

        // Ordinary samples never queue behind OCR. An explicit decision can
        // supersede an in-flight sample and always gets a new, full-resolution OCR pass.
        if !force {
            if work != nil { return [] }
            if let last, !last.sampling.shouldCapture(at: now) {
                scene.observe(view, text: last.text)
                return last.text
            }
        }
        let previous = last
        let oldWork = work
        oldWork?.cancel()
        generation &+= 1
        let epoch = generation
        let job = Task.detached(priority: force ? .userInitiated : .utility) { () throws -> Sample in
            // Keep at most one capture/OCR request running even on repeated force calls.
            if let oldWork { _ = await oldWork.result }
            try Task.checkCancellation()
            let frame = try await SkyVision.capture(view.target)
            let reduced = Self.thumbnail(frame.image)
            let changed = reduced.isEmpty || previous?.frame.windowID != frame.windowID ||
                previous?.thumbnail != reduced
            var policy = previous?.sampling ?? SkyDipSampling()
            let refresh = policy.sampled(at: frame.capturedAt, changed: changed, force: force)
            try Task.checkCancellation()
            let regions = refresh ? try frame.textRegions() : nil
            let text = regions?.map { String($0.0.prefix(100)) } ?? previous?.text ?? []
            try Task.checkCancellation()
            return Sample(frame: frame, thumbnail: reduced, text: text, regions: regions, sampling: policy)
        }
        work = job
        do {
            let sample = try await withTaskCancellationHandler {
                try await job.value
            } onCancel: { job.cancel() }
            try Task.checkCancellation()
            guard epoch == generation, valid(view.target),
                  ProcessInfo.processInfo.systemUptime - sample.frame.capturedAt < 1 else {
                throw SkyDipBlock.changed
            }
            work = nil
            if let previous, previous.frame.windowID != sample.frame.windowID { scene = SkyDipScene() }
            last = sample
            scene.observe(view, text: sample.text)
            return sample.text
        } catch {
            if epoch == generation {
                work = nil
                // Speech finalization may cancel a preview just as the user's
                // committed request needs the previous valid context.
                if !Task.isCancelled { reset() }
            }
            throw error
        }
    }

    /// A tiny local luminance sample catches even localized movement. It only
    /// schedules OCR, never identifies a control or confirms an action.
    private nonisolated static func thumbnail(_ image: CGImage) -> [UInt8] {
        let width = 128, height = 80
        var pixels = [UInt8](repeating: 0, count: width * height)
        let ok = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? pixels : []
    }
}
