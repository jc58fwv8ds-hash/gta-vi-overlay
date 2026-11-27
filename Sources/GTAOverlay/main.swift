import AppKit
import Foundation
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var preview: NSWindow!
    private var overlay: OverlayWindow!
    private var source: VideoSource!
    private var detector = SubtitleChangeDetector()
    private var translator: PlamoTranslator!
    private var translationVersion = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        NSApp.activate(ignoringOtherApps: true)
        guard let url = videoURL(arguments: arguments) else {
            NSApp.terminate(nil)
            return
        }

        source = VideoSource(url: url)
        let model = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Models/plamo-3-translate-0.8b-gguf/plamo-3-translate-0.8b-Q4_K_M.gguf")
        translator = PlamoTranslator(modelURL: model)
        do { try translator.start() }
        catch {
            fputs("Translation startup: \(error.localizedDescription)\n", stderr)
            let alert = NSAlert()
            alert.messageText = "Translation could not start"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        preview = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 960, height: 540),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        preview.title = "GTA VI Overlay — Preparing Vision OCR…"
        preview.contentView = source.view
        preview.delegate = self
        preview.center()
        preview.makeKeyAndOrderFront(nil)
        overlay = OverlayWindow(over: preview.contentRect(forFrameRect: preview.frame))

        source.onResult = { [weak self] result, seconds in
            guard let self else { return }
            if let changed = self.detector.observe(result.text, at: seconds) {
                print(String(format: "[%7.2f] OCR (%.2f): %@", seconds, result.confidence, changed.replacingOccurrences(of: "\n", with: " | ")))
                self.translationVersion += 1
                let version = self.translationVersion
                Task {
                    do {
                        let translation = try await self.translator.translate(changed)
                        guard version == self.translationVersion else { return }
                        self.overlay.show(translation, above: result.top,
                                          videoSize: result.videoSize)
                        print("Translation: \(translation)")
                    } catch {
                        fputs("Translation failed: \(error.localizedDescription)\n", stderr)
                    }
                }
            } else if self.detector.current.isEmpty {
                self.translationVersion += 1
                self.overlay.clear()
            }
        }
        source.onError = { error in fputs("Vision OCR: \(error)\n", stderr) }
        source.onReady = { [weak self] in self?.preview.title = "GTA VI Overlay — Phase A" }
        source.start()
    }

    private func videoURL(arguments: [String]) -> URL? {
        if let path = arguments.dropFirst().first {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: url.path) { return url }
            let alert = NSAlert()
            alert.messageText = "Recording not found"
            alert.informativeText = url.path
            alert.runModal()
            return nil
        }
        let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("misuzu_demo.mp4")
        if FileManager.default.fileExists(atPath: local.path) { return local }
        let panel = NSOpenPanel()
        panel.message = "Choose a recording with English subtitles"
        panel.allowedContentTypes = [.movie, .mpeg4Movie]
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        source?.stop()
        translator?.stop()
        overlay?.close()
    }

    func applicationDidResignActive(_ notification: Notification) {
        overlay?.orderOut(nil)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        alignOverlay()
    }

    func windowDidMove(_ notification: Notification) { alignOverlay() }
    func windowDidResize(_ notification: Notification) { alignOverlay() }
    func windowDidMiniaturize(_ notification: Notification) { overlay.orderOut(nil) }
    func windowDidDeminiaturize(_ notification: Notification) { alignOverlay() }

    private func alignOverlay() {
        guard let preview, let overlay, !preview.isMiniaturized else { return }
        overlay.setFrame(preview.contentRect(forFrameRect: preview.frame), display: true)
        overlay.orderFrontRegardless()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
