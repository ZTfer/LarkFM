import Foundation

public struct ShowNoteInline: Sendable, Hashable {
    public var text: String
    public let bold: Bool
    public let italic: Bool
    public let link: URL?

    public init(_ text: String, bold: Bool = false, italic: Bool = false, link: URL? = nil) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.link = link
    }
}

public enum ShowNoteBlock: Sendable, Hashable {
    case paragraph([ShowNoteInline])
    case heading(level: Int, content: [ShowNoteInline])
    case quote([ShowNoteBlock])
    case list(ordered: Bool, items: [[ShowNoteBlock]])
    case image(url: URL, alt: String?)
}

/// Reads the subset of HTML useful in podcast descriptions without loading a document.
public enum ShowNotesParser {
    private static let tags = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?(?:-->|\z)|</?[a-zA-Z][a-zA-Z0-9:_-]*(?=[\s/>])(?:[^<>"']|"[^"]*"|'[^']*')*>|<![a-zA-Z][^>]*>"#
    )
    private static let attributes = try! NSRegularExpression(
        pattern: #"(?:^|\s)([^\s=/]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
    )
    private static let entities = try! NSRegularExpression(pattern: #"&(#x[\da-fA-F]+|#X[\da-fA-F]+|#\d+|[a-zA-Z]+);"#)
    private static let namedEntities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00a0}",
        "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "hellip": "…", "bull": "•", "middot": "·", "copy": "©", "reg": "®", "trade": "™",
        "eacute": "é", "laquo": "«", "raquo": "»",
    ]

    public static func blocks(from raw: String?, originalURL: URL? = nil) -> [ShowNoteBlock] {
        guard let raw, !raw.isEmpty else { return [] }

        let range = NSRange(raw.startIndex..., in: raw)
        let base = originalURL.flatMap { webURL($0.absoluteString) }
        guard tags.firstMatch(in: raw, range: range) != nil else {
            let text = decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [.paragraph([ShowNoteInline(text)])]
        }

        var builder = Builder(base: base)
        var end = raw.startIndex
        tags.enumerateMatches(in: raw, range: range) { match, _, _ in
            guard let match, let tag = Range(match.range, in: raw) else { return }
            builder.appendText(raw[end..<tag.lowerBound])
            builder.consume(raw[tag].dropFirst().dropLast())
            end = tag.upperBound
        }
        builder.appendText(raw[end...])
        return builder.finish()
    }

    public static func webURL(_ raw: String, relativeTo base: URL? = nil) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = ""
        var end = text.startIndex
        entities.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, _ in
            guard let match, let range = Range(match.range, in: text),
                  let codeRange = Range(match.range(at: 1), in: text) else { return }
            result += text[end..<range.lowerBound]
            let code = text[codeRange]
            if code.hasPrefix("#") {
                let hex = code.hasPrefix("#x") || code.hasPrefix("#X")
                let scalar = UInt32(code.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10).flatMap(Unicode.Scalar.init)
                if let scalar, scalar.value != 0 { result.unicodeScalars.append(scalar) }
            } else {
                result += namedEntities[String(code)] ?? String(text[range])
            }
            end = range.upperBound
        }
        result += text[end...]
        return result
    }

    private struct Tag {
        let name: String
        let closing: Bool
        let arguments: String

        var selfClosing: Bool { arguments.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("/") }

        init(_ body: Substring) {
            closing = body.hasPrefix("/")
            let content = closing ? body.dropFirst() : body
            let name = content.prefix { !($0.isWhitespace || $0 == "/") }
            self.name = name.lowercased()
            arguments = String(content.dropFirst(name.count))
        }

        func attribute(_ name: String) -> String? {
            let matches = ShowNotesParser.attributes.matches(in: arguments,
                                                              range: NSRange(arguments.startIndex..., in: arguments))
            for match in matches {
                guard let key = Range(match.range(at: 1), in: arguments),
                      arguments[key].lowercased() == name else { continue }
                for group in 2...4 {
                    if let range = Range(match.range(at: group), in: arguments) {
                        return ShowNotesParser.decodeEntities(String(arguments[range]))
                    }
                }
            }
            return nil
        }
    }

    private struct Builder {
        enum Kind: Equatable {
            case root, quote, list(Bool), item
        }

        struct Group {
            let kind: Kind
            var blocks: [ShowNoteBlock] = []
            var items: [[ShowNoteBlock]] = []
        }

        struct Mark {
            let tag: String
            let link: URL?
        }

        let base: URL?
        private var groups = [Group(kind: .root)]
        private var marks: [Mark] = []
        private var runs: [ShowNoteInline] = []
        private var heading: Int?
        private var suppressedTag: String?
        private var suppressionDepth = 0
        private var pendingSpace = false

        init(base: URL?) { self.base = base }

        mutating func appendText(_ input: Substring) {
            guard suppressedTag == nil, !input.isEmpty else { return }
            let text = ShowNotesParser.decodeEntities(String(input))
            var line = ""
            for character in text {
                if character.isWhitespace && character != "\u{00a0}" {
                    pendingSpace = !line.isEmpty || (runs.last?.text.last.map { $0 != "\n" } ?? false)
                } else {
                    if pendingSpace { line.append(" ") }
                    line.append(character)
                    pendingSpace = false
                }
            }
            appendRun(line)
        }

        mutating func consume(_ body: Substring) {
            guard !body.hasPrefix("!") else { return }
            let tag = Tag(body)
            if let suppressedTag {
                if tag.name == suppressedTag {
                    if tag.closing {
                        suppressionDepth -= 1
                        if suppressionDepth == 0 { self.suppressedTag = nil }
                    } else if !tag.selfClosing && !["script", "style", "iframe"].contains(suppressedTag) {
                        suppressionDepth += 1
                    }
                }
                return
            }
            if ["script", "style", "iframe", "object", "svg", "math", "audio", "video", "canvas", "template",
                "noscript", "head", "form", "textarea"].contains(tag.name) {
                if !tag.closing && !tag.selfClosing {
                    suppressedTag = tag.name
                    suppressionDepth = 1
                }
                return
            }

            switch tag.name {
            case "p", "div", "section", "article", "header", "footer", "address", "pre", "hr",
                 "table", "tr", "figure", "figcaption":
                flush()
            case "h1", "h2", "h3", "h4", "h5", "h6":
                flush()
                if !tag.closing { heading = tag.name.last?.wholeNumberValue }
            case "blockquote":
                if tag.closing {
                    close(through: groups.lastIndex { $0.kind == .quote })
                } else {
                    open(.quote)
                }
            case "ul", "ol":
                let kind = Kind.list(tag.name == "ol")
                if tag.closing {
                    close(through: groups.lastIndex { $0.kind == kind })
                } else {
                    open(kind)
                }
            case "li":
                startOrCloseItem(closing: tag.closing)
            case "br" where !tag.closing:
                pendingSpace = false
                if !runs.isEmpty { appendRun("\n") }
            case "img" where !tag.closing:
                if let src = tag.attribute("src"), let url = ShowNotesParser.webURL(src, relativeTo: base) {
                    flush()
                    let alt = tag.attribute("alt")?.trimmingCharacters(in: .whitespacesAndNewlines)
                    emit(.image(url: url, alt: alt?.isEmpty == false ? alt : nil))
                }
            case "a", "b", "strong", "i", "em":
                if pendingSpace {
                    appendRun(" ")
                    pendingSpace = false
                }
                if tag.closing {
                    if let index = marks.lastIndex(where: { $0.tag == tag.name }) { marks.remove(at: index) }
                } else if !tag.selfClosing {
                    let link = tag.name == "a"
                        ? tag.attribute("href").flatMap { ShowNotesParser.webURL($0, relativeTo: base) }
                        : nil
                    marks.append(Mark(tag: tag.name, link: link))
                }
            default:
                break
            }
        }

        mutating func finish() -> [ShowNoteBlock] {
            flush()
            close(through: 1)
            return groups[0].blocks
        }

        private mutating func appendRun(_ text: String) {
            guard !text.isEmpty else { return }
            let run = ShowNoteInline(
                text,
                bold: marks.contains { $0.tag == "b" || $0.tag == "strong" },
                italic: marks.contains { $0.tag == "i" || $0.tag == "em" },
                link: marks.last { $0.tag == "a" }?.link
            )
            if let last = runs.last, last.bold == run.bold, last.italic == run.italic, last.link == run.link {
                runs[runs.count - 1].text += text
            } else {
                runs.append(run)
            }
        }

        private mutating func flush() {
            let level = heading
            heading = nil
            pendingSpace = false
            while let last = runs.last {
                let text = String(last.text.reversed().drop(while: \.isWhitespace).reversed())
                if text.isEmpty {
                    runs.removeLast()
                } else {
                    runs[runs.count - 1].text = text
                    break
                }
            }
            guard !runs.isEmpty else { return }
            emit(level.map { .heading(level: $0, content: runs) } ?? .paragraph(runs))
            runs.removeAll(keepingCapacity: true)
        }

        private mutating func open(_ kind: Kind) {
            flush()
            // Bound recursive output so damaged or unusually deep markup remains renderable.
            if groups.count < 32 { groups.append(Group(kind: kind)) }
        }

        private mutating func close(through index: Int?) {
            guard let index, index > 0, index < groups.count else { return }
            flush()
            while groups.count > index {
                let group = groups.removeLast()
                switch group.kind {
                case .root:
                    break
                case .quote:
                    if !group.blocks.isEmpty { emit(.quote(group.blocks)) }
                case .list(let ordered):
                    if !group.items.isEmpty { emit(.list(ordered: ordered, items: group.items)) }
                case .item:
                    if !group.blocks.isEmpty { groups[groups.count - 1].items.append(group.blocks) }
                }
            }
        }

        private mutating func startOrCloseItem(closing: Bool) {
            guard let list = groups.lastIndex(where: {
                if case .list = $0.kind { return true }
                return false
            }) else {
                flush()
                return
            }
            close(through: list + 1)
            if !closing { open(.item) }
        }

        private mutating func emit(_ block: ShowNoteBlock) {
            let last = groups.count - 1
            if case .list = groups[last].kind {
                groups[last].items.append([block])
            } else {
                groups[last].blocks.append(block)
            }
        }
    }
}
