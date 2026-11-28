import AppKit
import CoreGraphics
import Foundation

protocol InputSource: AnyObject {
    var contentView: NSView { get }
    /// The most recent frame that went through OCR, for snapshots.
    var latestFrame: CGImage? { get }
    var onResult: ((OCRResult, TimeInterval) -> Void)? { get set }
    var onError: ((Error) -> Void)? { get set }
    var onReady: (() -> Void)? { get set }
    var onEnd: (() -> Void)? { get set }
    func start()
    func stop()
    /// Drops the current OCR engine so the next frame starts from a clean one.
    func resetOCR()
    /// Switches subtitle OCR between English/Spanish (translation) and
    /// Japanese (collection mode). Takes effect on the next frames.
    func setJapaneseOCR(_ on: Bool)
}
