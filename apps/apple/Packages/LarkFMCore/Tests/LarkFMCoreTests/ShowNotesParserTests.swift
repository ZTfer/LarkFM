import Foundation
import Testing
@testable import LarkFMCore

struct ShowNotesParserTests {
    @Test func keepsInlineLinksAndNestedEmphasisInMixedLanguageParagraphs() {
        let original = URL(string: "https://example.org/episodes/42")!
        let notes = """
        <h2>本期节目 &amp; Show Notes</h2>
        <p>欢迎 <strong>to <em>LarkFM</em></strong>，阅读 <a href="../notes?x=1&amp;y=2"><b>原文</b></a> 以及后续。<br>第二行。</p>
        """
        #expect(ShowNotesParser.blocks(from: notes, originalURL: original) == [
            .heading(level: 2, content: [ShowNoteInline("本期节目 & Show Notes")]),
            .paragraph([
                ShowNoteInline("欢迎 "),
                ShowNoteInline("to ", bold: true),
                ShowNoteInline("LarkFM", bold: true, italic: true),
                ShowNoteInline("，阅读 "),
                ShowNoteInline("原文", bold: true, link: URL(string: "https://example.org/notes?x=1&y=2")),
                ShowNoteInline(" 以及后续。\n第二行。"),
            ]),
        ])
    }

    @Test func retainsQuotesListsAndImagesEvenWhenListItemEndsAreOmitted() {
        let notes = """
        <blockquote><p>一句引文</p></blockquote>
        <ol><li><i>First</i><ul><li>内部链接 <a href="/docs">docs</a></ul><li>
          <img data-src="/wrong" src='/covers/one.png' alt="A > B &amp; C">
        </ol>
        """
        let original = URL(string: "https://example.org/episode")!
        #expect(ShowNotesParser.blocks(from: notes, originalURL: original) == [
            .quote([.paragraph([ShowNoteInline("一句引文")])]),
            .list(ordered: true, items: [
                [.paragraph([ShowNoteInline("First", italic: true)]),
                 .list(ordered: false, items: [
                    [.paragraph([ShowNoteInline("内部链接 "), ShowNoteInline("docs", link: URL(string: "https://example.org/docs"))])],
                 ])],
                [.image(url: URL(string: "https://example.org/covers/one.png")!, alt: "A > B & C")],
            ]),
        ])
    }

    @Test func ignoresEmbeddedContentAndKeepsUnknownOrDamagedMarkupReadable() {
        let notes = """
        <script> <p>secret</p> </script><style>stylesheet</style><iframe><b>hidden</b></iframe>
        <!-- commentary --><card>标题 &#x4e2d;&#25991;</card> <embed src="https://example.org/video">
        <a href="javascript&#58;alert(1)">Bad link</a><img src="file:///tmp/cover">
        <a data-href="https://malicious.example/" href="/relative">Relative</a><p>Last <strong>bold
        """
        #expect(ShowNotesParser.blocks(from: notes) == [
            .paragraph([ShowNoteInline("标题 中文 Bad link Relative")]),
            .paragraph([ShowNoteInline("Last "), ShowNoteInline("bold", bold: true)]),
        ])
        #expect(ShowNotesParser.blocks(from: "2 < 3\n中文 &amp; English") == [
            .paragraph([ShowNoteInline("2 < 3\n中文 & English")]),
        ])
        #expect(ShowNotesParser.blocks(from: "<p>Visible</p><!-- unclosed") == [
            .paragraph([ShowNoteInline("Visible")]),
        ])
    }
}
