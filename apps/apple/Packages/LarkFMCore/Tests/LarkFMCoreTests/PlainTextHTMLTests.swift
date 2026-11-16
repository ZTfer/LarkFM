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
