import SwiftUI
import CoreFoundation
import NaturalLanguage

enum RubyMode: String, CaseIterable { case all = "全部", hard = "仅难词", off = "关闭" }

struct ReadingUnit: Sendable {
    let word: String
    let kana: String?
    static let familiar: Set<String> = ["今日","明日","昨日","私","今","人","月","年","日","時","分","会議","仕事","何","日本","時間","予定"]
    private static let verified = [
        "修正":"しゅうせい","影響":"えいきょう","影響範囲":"えいきょうはんい","調査":"ちょうさ","残り":"のこり",
        "今日中":"きょうじゅう","今日":"きょう","昨日":"きのう","確認":"かくにん","予定":"よてい",
        "単体":"たんたい","完了":"かんりょう","対応":"たいおう","設計":"せっけい","設計書":"せっけいしょ",
        "整理":"せいり","機能":"きのう","進捗":"しんちょく","未定":"みてい","現在":"げんざい"
    ]
    var kanji: Bool { word.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) } }

    // Prefer the longest matching custom reading at each position. Only the gaps
    // go through the tokenizer, so a domain term can span several system tokens.
    static func units(_ text: String, custom: [GlossaryEntry]) -> [ReadingUnit] {
        let words = custom.filter { !$0.reading.isEmpty && text.contains($0.term) && !$0.term.isEmpty }
            .sorted { $0.term.count > $1.term.count }
        guard !words.isEmpty else { return units(text) }
        var result = [ReadingUnit]()
        var start = text.startIndex
        var cursor = start
        while cursor < text.endIndex {
            guard let word = words.first(where: { text[cursor...].hasPrefix($0.term) }) else {
                cursor = text.index(after: cursor)
                continue
            }
            if start < cursor { result += units(String(text[start..<cursor])) }
            let end = text.index(cursor, offsetBy: word.term.count)
            result.append(ReadingUnit(word: String(text[cursor..<end]), kana: word.reading))
            cursor = end
            start = end
        }
        if start < text.endIndex { result += units(String(text[start...])) }
        return result
    }

    // Keep punctuation and whitespace skipped by the tokenizer in the original order.
    static func units(_ text: String) -> [ReadingUnit] {
        let source = text as NSString
        let locale = CFLocaleCreate(nil, CFLocaleIdentifier("ja_JP" as CFString))
        let latin = kCFStringTokenizerAttributeLatinTranscription
        guard let tokenizer = CFStringTokenizerCreate(nil, text as CFString,
            CFRange(location: 0, length: source.length), kCFStringTokenizerUnitWord | latin, locale) else {
            return [ReadingUnit(word: text, kana: nil)]
        }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var result = [ReadingUnit]()
        var offset = 0
        while CFStringTokenizerAdvanceToNextToken(tokenizer).rawValue != 0 {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            guard range.location >= offset, range.length > 0, range.location + range.length <= source.length else { break }
            if range.location > offset {
                result.append(ReadingUnit(word: source.substring(with: NSRange(location: offset, length: range.location-offset)), kana: nil))
            }
            let word = source.substring(with: NSRange(location: range.location, length: range.length))
            var kana = verified[word]
            if kana == nil, ReadingUnit(word: word, kana: nil).kanji,
               let transcription = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, latin) as? String {
                let tag: NLTag? = tagger.tag(at: String.Index(utf16Offset: range.location, in: text), unit: .word, scheme: .nameType).0
                if tag != .personalName && tag != .organizationName && tag != .placeName,
                   let value = transcription.replacingOccurrences(of: " ", with: "")
                    .applyingTransform(StringTransform.latinToHiragana, reverse: false), !value.isEmpty,
                   value.unicodeScalars.allSatisfy({ (0x3041...0x309f).contains($0.value) || $0.value == 0x30fc }) {
                    kana = value
                }
            }
            result.append(ReadingUnit(word: word, kana: kana))
            offset = range.location + range.length
        }
        if offset < source.length { result.append(ReadingUnit(word: source.substring(from: offset), kana: nil)) }
        return result
    }
}

private struct WordWrap: Layout {
    private func lines(_ parts: Subviews, width: CGFloat) -> ([CGPoint],CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        var origins = [CGPoint]()
        for item in parts {
            let size = item.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width {
                y += height + 5
                x = 0; height = 0
            }
            origins.append(CGPoint(x: x,y: y))
            x += size.width
            height = max(height, size.height)
        }
        return (origins,CGSize(width: width,height: y+height))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        lines(subviews, width: proposal.width ?? 320).1
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = lines(subviews, width: bounds.width).0
        for (i,item) in subviews.enumerated() {
            item.place(at: CGPoint(x: bounds.minX+points[i].x, y: bounds.minY+points[i].y),
                       anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

private struct ReadingKey: Equatable {
    let text: String
    let mode: RubyMode
    let glossary: Data
}

struct JapaneseReading: View {
    let text: String
    var scale: CGFloat = 1
    @AppStorage("expression.ruby") private var mode: RubyMode = .all
    @AppStorage("expression.rubyScale") private var rubyScale = 1.0
    @AppStorage("expression.font") private var fontSize = 23.0
    @ScaledMetric(relativeTo: .body) private var factor: CGFloat = 1
    @AppStorage("v022.customGlossary") private var glossary = Data()
    @State private var parsed = ""
    @State private var parsedGlossary = Data()
    @State private var units = [ReadingUnit]()
    private var size: CGFloat { factor * CGFloat(fontSize) * scale }

    var body: some View {
        Group {
            if mode == .off || text != parsed {
                Text(text).font(.system(size: size, weight: .semibold))
                    .lineSpacing(mode == .off ? 4 : size * 0.6)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                WordWrap {
                    ForEach(units.indices, id: \.self) { i in
                        let item = units[i]
                        let hide = mode == .hard && ReadingUnit.familiar.contains(item.word)
                        VStack(spacing: 1) {
                            Text(hide || !item.kanji ? " " : (item.kana ?? "？"))
                                .font(.system(size: size * CGFloat(rubyScale) * 0.5))
                                .lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(accent)
                            Text(item.word).font(.system(size: size, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: ReadingKey(text: text, mode: mode, glossary: glossary)) {
            guard mode != .off, parsed != text || parsedGlossary != glossary else { return }
            let value = text, data = glossary
            let parts = await Task.detached(priority: .userInitiated) {
                ReadingUnit.units(value, custom: ITGlossary.decode(data))
            }.value
            guard !Task.isCancelled else { return }
            units = parts
            parsed = value
            parsedGlossary = data
        }
    }
}

struct ReadingSettings: View {
    @AppStorage("expression.ruby") private var mode: RubyMode = .all
    @AppStorage("expression.rubyScale") private var rubyScale = 1.0
    @AppStorage("expression.font") private var fontSize = 23.0
    @AppStorage("expression.back") private var back = false
    var body: some View {
        Section("日语照读") {
            Picker("假名", selection: $mode) {
                ForEach(RubyMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Stepper("日语正文 \(Int(fontSize)) pt", value: $fontSize, in: 16...38, step: 1)
            Stepper("假名 \(Int((rubyScale*100).rounded()))%", value: $rubyScale, in: 0.8...1.6, step: 0.1)
            Toggle("始终显示中文回译", isOn: $back)
            Text("读音由设备估算，仅难词模式会隐藏常用词注音。问号表示读音未确认，专名请自行核对。").font(.footnote)
        }
    }
}
