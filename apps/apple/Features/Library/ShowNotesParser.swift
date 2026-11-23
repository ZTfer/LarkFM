import Foundation
import LarkFMCore

enum ShowNoteBlock: Hashable {
    case paragraph(String)
    case orderedList([String])
    case bulletList([String])
    case link(text: String, url: URL)
    case image(URL)
}

/// Turns episode show-notes HTML into a small set of blocks the detail screen can render.
enum ShowNotesParser {
    static func blocks(from raw: String?) -> [ShowNoteBlock] {
        guard let raw else { return [] }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.range(of: "<[a-zA-Z/!]", options: .regularExpression) == nil {
            let text = PlainTextHTML.strip(trimmed)
            return text.isEmpty ? [] : [.paragraph(text)]
        }
        return scan(trimmed)
    }

    private static func scan(_ html: String) -> [ShowNoteBlock] {
        var blocks: [ShowNoteBlock] = []
        var index = html.startIndex
        var textBuffer = ""

        func flushText() {
            let plain = PlainTextHTML.strip(textBuffer)
            textBuffer = ""
            if !plain.isEmpty {
                blocks.append(.paragraph(plain))
            }
        }

        while index < html.endIndex {
            guard let tagStart = html[index...].firstIndex(of: "<") else {
                textBuffer.append(contentsOf: html[index...])
                break
            }
            textBuffer.append(contentsOf: html[index..<tagStart])
            guard let tagEnd = html[tagStart...].firstIndex(of: ">") else {
                textBuffer.append(contentsOf: html[tagStart...])
                break
            }
            let tagBody = String(html[html.index(after: tagStart)..<tagEnd])
            let name = tagName(tagBody)
            index = html.index(after: tagEnd)

            switch name {
            case "br":
                textBuffer.append("\n")
            case "/p", "/div", "/h1", "/h2", "/h3", "/h4", "/blockquote":
                flushText()
            case "p", "div", "h1", "h2", "h3", "h4", "blockquote":
                if !textBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    flushText()
                } else {
                    textBuffer = ""
                }
            case "ol", "ul":
                flushText()
                let closing = "</\(name)>"
                if let end = html.range(of: closing, options: .caseInsensitive, range: index..<html.endIndex) {
                    let items = listItems(in: String(html[index..<end.lowerBound]))
                    if !items.isEmpty {
                        blocks.append(name == "ol" ? .orderedList(items) : .bulletList(items))
                    }
                    index = end.upperBound
                }
            case "a":
                flushText()
                if let href = attribute("href", in: tagBody),
                   let url = httpURL(href),
                   let end = html.range(of: "</a>", options: .caseInsensitive, range: index..<html.endIndex) {
                    let label = PlainTextHTML.strip(String(html[index..<end.lowerBound]))
                    blocks.append(.link(text: label.isEmpty ? url.absoluteString : label, url: url))
                    index = end.upperBound
                }
            case "img":
                flushText()
                if let src = attribute("src", in: tagBody), let url = httpURL(src) {
                    blocks.append(.image(url))
                }
            default:
                break
            }
        }
        flushText()
        return blocks
    }

    private static func listItems(in html: String) -> [String] {
        var items: [String] = []
        var rest = html[...]
        while let open = rest.range(of: "<li", options: .caseInsensitive) {
            guard let closeBracket = rest[open.upperBound...].firstIndex(of: ">") else { break }
            let contentStart = rest.index(after: closeBracket)
            guard let close = rest[contentStart...].range(of: "</li>", options: .caseInsensitive) else { break }
            let text = PlainTextHTML.strip(String(rest[contentStart..<close.lowerBound]))
            if !text.isEmpty {
                items.append(text)
            }
            rest = rest[close.upperBound...]
        }
        return items
    }

    private static func tagName(_ tagBody: String) -> String {
        let trimmed = tagBody.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = trimmed.prefix { $0.isLetter || $0 == "/" }
        return String(name)
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = #"(?i)\#(name)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag))
        else { return nil }
        for group in 1...3 {
            if let range = Range(match.range(at: group), in: tag), !range.isEmpty {
                return String(tag[range])
                    .replacingOccurrences(of: "&amp;", with: "&")
            }
        }
        return nil
    }

    private static func httpURL(_ raw: String) -> URL? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: cleaned),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }
        return url
    }
}
