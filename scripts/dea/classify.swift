import AppKit
import NaturalLanguage
let path = CommandLine.arguments[1]
let data = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path))) as! [String: Any]
let checker = NSSpellChecker.shared
func ok(_ word: String, _ lang: String) -> Bool {
    let r = checker.checkSpelling(of: word, startingAt: 0, language: lang, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
    return r.location == NSNotFound
}
func isName(_ term: String) -> Bool {
    let tagger = NLTagger(tagSchemes: [.nameType])
    let text = "I met \(term) yesterday."
    tagger.string = text
    var found = false
    tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
        if tag == .personalName || tag == .placeName || tag == .organizationName,
           term.contains(text[range]) { found = true }
        return true
    }
    return found
}
var out: [[String: Any]] = []
func classify(_ term: String) -> String {
    let words = term.split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "’" }).map(String.init)
    if words.isEmpty { return "numeric" }
    if term.count <= 2 { return "short" }
    let ordinary = words.allSatisfy { w in ok(w.lowercased(), "en") || ok(w.lowercased(), "es") || ok(w, "en") }
    if ordinary { return "context" }
    if isName(term) || ok(term, "en") { return "context_name" }
    return "rewrite"
}
for e in data["appendix"] as! [[String]] { out.append(["term": e[0], "meaning": e[1], "section": "drug", "class": classify(e[0])]) }
for e in data["additional"] as! [[String: String]] { out.append(["term": e["term"]!, "meaning": e["meaning"]!, "section": e["section"]!, "class": classify(e["term"]!)]) }
let json = try! JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted])
FileManager.default.createFile(atPath: CommandLine.arguments[2], contents: json)
var counts: [String: Int] = [:]
for o in out { counts[o["class"] as! String, default: 0] += 1 }
print(counts)
