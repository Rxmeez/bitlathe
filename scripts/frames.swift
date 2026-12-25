// Records one app's window for scripts/frames.sh: <pid> <the app's log> <prefix of the pictures> <ms after each mark>.
import AppKit
import CoreImage
import ScreenCaptureKit

let pid = pid_t(CommandLine.arguments[1])!, log = CommandLine.arguments[2], prefix = CommandLine.arguments[3], span = Int(CommandLine.arguments[4])!

final class Recorder: NSObject, SCStreamOutput, @unchecked Sendable {
    var frames: [(ms: Int, image: CGImage)] = []
    let context = CIContext()
    let lock = NSLock()
    /// Kept only near a mark: a minute of pictures would not fit in memory.
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue, let pixels = buffer.imageBuffer else { return }
        // When it was shown, on the clock the marks use.
        let shown = (info[.displayTime] as? UInt64).map { CMClockMakeHostTimeFromSystemUnits($0).seconds } ?? CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let ms = Int((Date().timeIntervalSince1970 - (CMClockGetTime(CMClockGetHostTimeClock()).seconds - shown)) * 1000)
        let ci = CIImage(cvImageBuffer: pixels)
        guard let image = context.createCGImage(ci, from: ci.extent) else { return }
        lock.lock(); frames.append((ms, image)); lock.unlock()
    }
}

func marks() -> [(name: String, ms: Int)] {
    ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").compactMap {
        let p = $0.split(separator: " ")
        return p.count == 3 && p[0] == "mark" ? Int(p[2]).map { (String(p[1]), $0) } : nil
    }
}

_ = NSApplication.shared
Task {
    do {
        var window: SCWindow?
        for _ in 0..<60 where window == nil {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            window = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 400 }.max { $0.frame.width < $1.frame.width }
            if window == nil { try await Task.sleep(for: .milliseconds(100)) }
        }
        guard let window else { print("no window"); exit(1) }
        let config = SCStreamConfiguration()
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 8
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let filter = SCContentFilter(desktopIndependentWindow: window)
        config.width = Int(window.frame.width); config.height = Int(window.frame.height)
        let recorder = Recorder()
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
        try await stream.startCapture()
        var size = window.frame.size, saved = Set<Int>()
        let start = Date()
        while Date().timeIntervalSince(start) < 90 {
            try await Task.sleep(for: .milliseconds(100))
            let marks = marks(), now = Int(Date().timeIntervalSince1970 * 1000)
            // The steps may resize the window.
            if let w = NSWindowSize(window.windowID), w != size {
                size = w
                config.width = Int(w.width); config.height = Int(w.height)
                try? await stream.updateConfiguration(config)
            }
            recorder.lock.lock(); let frames = recorder.frames; recorder.lock.unlock()
            for (i, mark) in marks.enumerated() where mark.name != "end" && !saved.contains(i) && now > mark.ms + span + 300 {
                saved.insert(i)
                // The one before the mark shows what it started from.
                let before = frames.last { $0.ms < mark.ms }.map { [(ms: mark.ms, image: $0.image)] } ?? []
                for f in before + frames.filter({ $0.ms >= mark.ms && $0.ms <= mark.ms + span }) {
                    let path = "\(prefix)-\(mark.name)-\(String(format: "%04d", f.ms - mark.ms)).png"
                    try? NSBitmapImageRep(cgImage: f.image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    print(path)
                }
            }
            recorder.lock.lock()
            let keepFrom = marks.enumerated().filter { !saved.contains($0.offset) && $0.element.name != "end" }.map(\.element.ms).min() ?? now
            if let first = recorder.frames.lastIndex(where: { $0.ms < min(keepFrom, now - 200) }) { recorder.frames.removeFirst(first) }
            recorder.lock.unlock()
            if marks.last?.name == "end", saved.count == marks.count - 1 { break }
        }
        try? await stream.stopCapture()
        exit(0)
    } catch { print("could not record: \(error.localizedDescription)"); exit(1) }
}

func NSWindowSize(_ id: CGWindowID) -> CGSize? {
    guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
          let bounds = info[kCGWindowBounds as String] as? [String: Double] else { return nil }
    return CGSize(width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
}
NSApplication.shared.run()
