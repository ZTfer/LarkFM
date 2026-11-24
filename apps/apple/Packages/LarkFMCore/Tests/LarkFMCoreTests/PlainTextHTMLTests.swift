import Foundation
import Testing
@testable import LarkFMCore

@Test func plainTextHTMLStripsTagsAndEntities() {
    let raw = "<p>Hello&nbsp;<b>World</b></p><br/>Next"
    let text = PlainTextHTML.strip(raw)
    #expect(text.contains("Hello"))
    #expect(text.contains("World"))
    #expect(!text.contains("<"))
    #expect(!text.contains("&nbsp;"))
}

@Test func plainTextHTMLEmptySafe() {
    #expect(PlainTextHTML.strip(nil).isEmpty)
    #expect(PlainTextHTML.strip("").isEmpty)
}

@Test func plainTextHTMLMemoizesResultsPerInput() {
    let firstRaw = "<p>alpha&nbsp;one</p>"
    let secondRaw = "<p>beta&nbsp;two</p>"

    #expect(PlainTextHTML.strip(firstRaw) == "alpha one")
    #expect(PlainTextHTML.strip(secondRaw) == "beta two")
    #expect(PlainTextHTML.cache.object(forKey: firstRaw as NSString) == "alpha one" as NSString)
    #expect(PlainTextHTML.cache.object(forKey: secondRaw as NSString) == "beta two" as NSString)
}
