import Foundation

public struct OPMLOutline: Hashable, Sendable, Identifiable {
    public var id: String { xmlURL + "|" + title }

    public let title: String
    public let xmlURL: String

    public init(title: String, xmlURL: String) {
        self.title = title
        self.xmlURL = xmlURL
    }
}

public struct OPMLDocument: Hashable, Sendable {
    public let title: String
    public let outlines: [OPMLOutline]

    public init(title: String = "LarkFM Subscriptions", outlines: [OPMLOutline]) {
        self.title = title
        self.outlines = outlines
    }
}

public enum OPMLError: Error, Sendable, Equatable {
    case empty
    case invalidXML
    case noFeeds
}

public enum OPMLCodec: Sendable {
    public static func parse(data: Data) throws -> OPMLDocument {
        let parser = OPMLXMLParser()
        return try parser.parse(data: data)
    }

    public static func serialize(_ document: OPMLDocument) -> Data {
        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<opml version=\"2.0\">",
            "<head><title>\(escape(document.title))</title></head>",
            "<body>",
        ]
        for outline in document.outlines {
            let text = escape(outline.title.isEmpty ? outline.xmlURL : outline.title)
            let url = escape(outline.xmlURL)
            lines.append("<outline type=\"rss\" text=\"\(text)\" title=\"\(text)\" xmlUrl=\"\(url)\" />")
        }
        lines.append("</body>")
        lines.append("</opml>")
        return Data(lines.joined(separator: "\n").utf8)
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

private final class OPMLXMLParser: NSObject, XMLParserDelegate {
    private var outlines: [OPMLOutline] = []
    private var title = "OPML"
    private var inHeadTitle = false
    private var titleBuffer = ""
    private var error: OPMLError?

    func parse(data: Data) throws -> OPMLDocument {
        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse() else {
            throw OPMLError.invalidXML
        }
        if let error { throw error }
        guard !outlines.isEmpty else { throw OPMLError.noFeeds }
        return OPMLDocument(title: title, outlines: outlines)
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        if name == "title" {
            inHeadTitle = true
            titleBuffer = ""
        }
        if name == "outline" {
            let xmlURL = attributeDict["xmlUrl"]
                ?? attributeDict["xmlurl"]
                ?? attributeDict["XMLURL"]
            guard let xmlURL, !xmlURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            let text = attributeDict["text"]
                ?? attributeDict["title"]
                ?? xmlURL
            outlines.append(OPMLOutline(title: text, xmlURL: xmlURL))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inHeadTitle {
            titleBuffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName.lowercased() == "title", inHeadTitle {
            let trimmed = titleBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { title = trimmed }
            inHeadTitle = false
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        error = .invalidXML
    }
}
