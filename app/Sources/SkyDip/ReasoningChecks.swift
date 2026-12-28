import AppKit
import MiniSkydiveKit

/// Synthetic fixtures only. Never request desktop permissions or connect the Python service.
@MainActor
extension SkyDipBench {
    private static func artwork(target: SkyDipTarget) throws -> Captured {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 240,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { throw SkyDipBlock.invalid }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 640, height: 240).fill()
        for (i, name) in ["1.  Cedar     $92", "2.  Birch      $51", "3.  Maple    $78"].enumerated() {
            (name as NSString).draw(at: CGPoint(x: 35, y: 168 - i*67),
                withAttributes: [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black])
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = rep.cgImage else { throw SkyDipBlock.invalid }
        return Captured(image: image, source: target, capturedAt: ProcessInfo.processInfo.systemUptime, windowID: 0)
    }

    static func checkReasoning() async throws {
        let target = SkyDipTarget(pid: 1, bundleID: "com.apple.Safari", windowTitle: "Fixture",
                                  bounds: CGRect(x: -640, y: 0, width: 640, height: 240))
        let frame = try artwork(target: target)
        let words = try frame.labels()
        guard words.joined(separator: " ").localizedCaseInsensitiveContains("Birch"),
              let data = frame.previewJPEG(around: CGPoint(x: -1, y: 239)),
              let crop = NSBitmapImageRep(data: data), crop.pixelsWide == 320, crop.pixelsHigh == 120,
              frame.previewJPEG(around: .zero) == nil else { throw SkyDipBlock.invalid }
        print("Verified local OCR and edge-clipped crop in a negative-origin window.")
        let prompt = """
        Choose the numbered row with the lowest price. Reply only with one valid JSON object,
        {"action":"choose","id":N}, where N is its integer row number. Recognized text follows.
        \(words.joined(separator: "\n"))
        """
        let list = NSPopUpButton(frame: .zero)
        list.addItems(withTitles: ["Cedar", "Birch", "Maple"])
        let input = SkyDipInput(observe: { target }) { command, _, active in
            DispatchQueue.main.sync {
                guard active(), case .click(_, let name) = command else { return SkyDipResult(.denied, "Mismatch") }
                list.selectItem(withTitle: name)
                return SkyDipResult(.verified, "Read back below")
            }
        }
        let start = ContinuousClock.now
        let generation = input.generation
        let response = try await SkyVision.local(prompt: prompt, frame: frame)
        let choice = try SkyDipChoice.decode(response)
        guard choice.action == .choose, choice.id == 2 else { throw SkyError("The model missed the cheapest row.") }
        let command = SkyDipCommand.click(CGPoint(x: -480, y: 120), "Birch")
        let selected = await input.execute(command, target: target, generation: generation)
        guard selected.verified, list.titleOfSelectedItem == "Birch" else { throw SkyDipBlock.invalid }
        print("On-device model to verified synthetic choice: \(start.duration(to: .now))")
        list.selectItem(at: 0)
        input.cancel()
        let late = await input.execute(command, target: target, generation: generation)
        guard late.status == .cancelled, list.titleOfSelectedItem == "Cedar" else { throw SkyDipBlock.invalid }
        print("Late visual proposal suppressed.")

        let desk = Desk()
        try desk.sources.add(name: "Offers", content: "Birch costs $51. Cedar costs $92. Maple costs $78.")
        try desk.sources.add(name: "Stock", content: "Birch is sold out. Maple and Cedar are in stock.")
        let combined = ContinuousClock.now
        desk.run("Compare selections and name only the cheapest item in stock.")
        for _ in 0..<750 where desk.working { try await Task.sleep(for: .milliseconds(20)) }
        guard !desk.working, desk.answer.localizedCaseInsensitiveContains("Maple"),
              !desk.answer.localizedCaseInsensitiveContains("Birch"),
              !desk.answer.localizedCaseInsensitiveContains("Cedar") else {
            throw SkyError("Failed cross-source check. \(desk.status) \(desk.answer)")
        }
        print("On-device answer across two selections: \(combined.duration(to: .now))")
        desk.privacyPause()
        guard desk.sources.entries.isEmpty, desk.answer.isEmpty else { throw SkyDipBlock.invalid }
    }
}
