import AppKit
import Foundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var preview: NSWindow!
    private var source: VideoSource!
    private var detector = SubtitleChangeDetector()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        let path = arguments.dropFirst().first ?? "misuzu_demo.mp4"
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            fputs("Video file not found: \(url.path)\n", stderr)
            NSApp.terminate(nil)
            return
        }

        source = VideoSource(url: url)
        preview = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 960, height: 540),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        preview.title = "GTA VI Overlay — Phase A"
        preview.contentView = source.view
        preview.delegate = self
        preview.center()
        preview.makeKeyAndOrderFront(nil)

        source.onResult = { [weak self] result, seconds in
            guard let self else { return }
            if let changed = self.detector.observe(result.text, at: seconds) {
                print(String(format: "[%7.2f] OCR (%.2f): %@", seconds, result.confidence, changed.replacingOccurrences(of: "\n", with: " | ")))
            }
        }
        source.onError = { error in fputs("Vision OCR: \(error)\n", stderr) }
        source.start()
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        source.stop()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
