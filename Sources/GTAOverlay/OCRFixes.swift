import Foundation

/// Known OCR misreads corrected before anything is looked up or translated
/// (supervisor note 1035 A3): "PSS" for the PS+ logo, "NARNING" for
/// WARNING. Data, like the dictionaries: data/ocr-fixes.json (canonical) is
/// synced to Application Support and read at launch; add a line when a
/// new misread is seen. Whole tokens only, case-sensitive, so ordinary
/// words are never touched.
enum OCRFixes {
    private struct Fix: Decodable { let wrong: String; let right: String }

    static let fileURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/GTAOverlay/ocr-fixes.json")
    static let table: [String: String] = load(from: fileURL)

    static func load(from url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url),
              let fixes = try? JSONDecoder().decode([Fix].self, from: data) else { return [:] }
        var map: [String: String] = [:]
        for fix in fixes where !fix.wrong.isEmpty { map[fix.wrong] = fix.right }
        return map
    }

    /// Replaces each whitespace-separated token that is (apart from
    /// surrounding punctuation) exactly a known misread.
    static func apply(_ text: String, table: [String: String] = table) -> String {
        guard !table.isEmpty else { return text }
        return text.components(separatedBy: "\n").map { line in
            line.components(separatedBy: " ").map { token -> String in
                if let right = table[token] { return right }
                let core = token.trimmingCharacters(in: .punctuationCharacters)
                guard !core.isEmpty, let right = table[core] else { return token }
                return token.replacingOccurrences(of: core, with: right)
            }.joined(separator: " ")
        }.joined(separator: "\n")
    }
}
