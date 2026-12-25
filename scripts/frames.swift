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
        // The steps may resize the window, and a change to a running recording can hang it: one size from the start.
        let size = (ProcessInfo.processInfo.environment["SIZE"] ?? "1280x820").split(separator: "x").compactMap { Int($0) }
        config.width = size[0]; config.height = size[1]
        config.scalesToFit = true
        let recorder = Recorder()
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(recorder, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
        try await stream.startCapture()
        var saved = Set<Int>()
        let start = Date()
        while Date().timeIntervalSince(start) < 90 {
            try await Task.sleep(for: .milliseconds(100))
            let marks = marks(), now = Int(Date().timeIntervalSince1970 * 1000)
            recorder.lock.lock(); let frames = recorder.frames; recorder.lock.unlock()
            for (i, mark) in marks.enumerated() where mark.name != "end" && !saved.contains(i) && now > mark.ms + span + 300 {
                saved.insert(i)
                // The one before the mark shows what it started from.
                let before = frames.last { $0.ms < mark.ms }.map { [(ms: mark.ms, image: $0.image)] } ?? []
                var last: Data?
                for f in before + frames.filter({ $0.ms >= mark.ms && $0.ms <= mark.ms + span }) {
                    let path = "\(prefix)-\(mark.name)-\(String(format: "%04d", f.ms - mark.ms)).png"
                    guard let png = NSBitmapImageRep(cgImage: f.image).representation(using: .png, properties: [:]), png != last else { continue }
                    last = png
                    try? png.write(to: URL(fileURLWithPath: path))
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

NSApplication.shared.run()
