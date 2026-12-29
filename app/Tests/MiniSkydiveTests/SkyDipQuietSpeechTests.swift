import Foundation
import Testing
@testable import MiniSkydiveKit
@testable import SkyDip

struct SkyDipQuietSpeechTests {
    @Test func gentleGainStillRejectsClicksAndIsBounded() {
        var gain = SkyDipSoftInput()
        var samples = [Int16](repeating: 45, count: 320)
        samples.withUnsafeMutableBufferPointer { gain.process($0.baseAddress!, count: $0.count) }
        #expect(samples.allSatisfy { (200...540).contains($0) })
        var gate = SkyDipSpeechGate()
        _ = samples.withUnsafeBufferPointer { gate.measure($0.baseAddress!, count: $0.count) }
        #expect(gate.active)
        var original = SkyDipSpeechGate()
        var soft = [Int16](repeating: 45, count: 320)
        _ = soft.withUnsafeBufferPointer { original.measure($0.baseAddress!, count: $0.count) }
        #expect(!original.active)
        soft[4] = Int16.min
        soft[14] = Int16.max
        soft.withUnsafeMutableBufferPointer { gain.process($0.baseAddress!, count: $0.count) }
        #expect(soft[4] == Int16.min && soft[14] == Int16.max)
        _ = soft.withUnsafeBufferPointer { original.measure($0.baseAddress!, count: $0.count) }
        #expect(!original.active)
    }

    @Test func steadyVeryLowNoiseDoesNotOpenGate() {
        var gain = SkyDipSoftInput(), gate = SkyDipSpeechGate()
        for _ in 0..<200 {
            var buf = [Int16](repeating: 6, count: 320)
            buf.withUnsafeMutableBufferPointer { gain.process($0.baseAddress!, count: $0.count) }
            _ = buf.withUnsafeBufferPointer { gate.measure($0.baseAddress!, count: $0.count) }
            #expect(!gate.active)
        }
    }
}
