import AppKit
import Foundation
import UniformTypeIdentifiers

private struct TranslationJob {
    let id: Int
    let text: String
    let seconds: TimeInterval
    let confidence: Float
    let top: CGFloat
    let videoSize: CGSize
    let lineCount: Int
    var attempt = 1
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var preview: NSWindow!
    private var overlay: OverlayWindow!
    private var source: VideoSource!
    private var detector = SubtitleChangeDetector()
    private var translator: PlamoTranslator!
    private var logger: DiagnosticLogger!
    private var pending: [TranslationJob] = []
    private var translating = false
    private var sourceEnded = false
    private var summaryWritten = false
    private var nextID = 0
    private var detectedLines = 0
    private var displayedLines = 0
    private var failedLines = 0
    private var lastDisplayAt = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        let arguments = CommandLine.arguments
        NSApp.activate(ignoringOtherApps: true)
        guard let url = videoURL(arguments: arguments) else {
            NSApp.terminate(nil)
            return
        }

        do { logger = try DiagnosticLogger() }
        catch {
            let alert = NSAlert()
            alert.messageText = "Diagnostic log could not be created"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        print("Diagnostic log: \(logger.url.path)")
        fflush(stdout)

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
            self.logger.record("ocr_frame", seconds: seconds,
                               fields: ["text": result.text, "confidence": result.confidence])
            if let changed = self.detector.observe(result.text, at: seconds) {
                print(String(format: "[%7.2f] OCR (%.2f): %@", seconds, result.confidence, changed.replacingOccurrences(of: "\n", with: " | ")))
                self.nextID += 1
                let job = TranslationJob(id: self.nextID, text: changed, seconds: seconds,
                                         confidence: result.confidence, top: result.top,
                                         videoSize: result.videoSize,
                                         lineCount: changed.components(separatedBy: "\n").count)
                self.detectedLines += job.lineCount
                self.pending.append(job)
                self.logger.record("detected", id: job.id, seconds: seconds,
                                   fields: ["text": changed, "lines": job.lineCount,
                                            "queue_depth": self.pending.count])
                self.processNextTranslation()
            } else if self.detector.current.isEmpty {
                if Date().timeIntervalSince(self.lastDisplayAt) > 0.7 {
                    self.overlay.clear()
                }
            }
        }
        source.onError = { [weak self] error in
            fputs("Vision OCR: \(error)\n", stderr)
            self?.logger.record("ocr_error", fields: ["reason": error.localizedDescription])
        }
        source.onReady = { [weak self] in self?.preview.title = "GTA VI Overlay — Phase A" }
        source.onEnd = { [weak self] in
            guard let self else { return }
            self.sourceEnded = true
            self.logger.record("source_end")
            self.writeSummaryIfReady()
        }
        source.start()
    }

    private func processNextTranslation() {
        guard !translating else { return }
        guard !pending.isEmpty else { writeSummaryIfReady(); return }
        let job = pending.removeFirst()
        translating = true
        logger.record("translation_started", id: job.id, seconds: job.seconds,
                      fields: ["attempt": job.attempt, "queue_depth": pending.count])
        Task { [weak self] in
            guard let self else { return }
            do {
                let translation = try await self.translator.translate(job.text)
                await MainActor.run {
                    self.overlay.show(translation, above: job.top, videoSize: job.videoSize)
                    self.lastDisplayAt = Date()
                    self.displayedLines += job.lineCount
                    self.logger.record("displayed", id: job.id, seconds: job.seconds,
                                       fields: ["translation": translation, "lines": job.lineCount,
                                                "overlay_visible": self.overlay.isVisible,
                                                "queue_depth": self.pending.count])
                    print("Translation: \(translation)")
                    self.translating = false
                    // Every detected block gets a visible interval, including fast changes.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                        self?.processNextTranslation()
                    }
                }
            } catch {
                await MainActor.run {
                    self.logger.record("translation_error", id: job.id, seconds: job.seconds,
                                       fields: ["attempt": job.attempt,
                                                "reason": error.localizedDescription])
                    if job.attempt < 2 {
                        var retry = job
                        retry.attempt += 1
                        self.pending.insert(retry, at: 0)
                    } else {
                        self.failedLines += job.lineCount
                        fputs("Translation failed for line \(job.id): \(error.localizedDescription)\n", stderr)
                    }
                    self.translating = false
                    self.processNextTranslation()
                }
            }
        }
    }

    private func writeSummaryIfReady() {
        guard sourceEnded, !translating, pending.isEmpty, !summaryWritten else { return }
        summaryWritten = true
        logger.record("summary", fields: ["detected_lines": detectedLines,
                                          "displayed_lines": displayedLines,
                                          "failed_lines": failedLines])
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
