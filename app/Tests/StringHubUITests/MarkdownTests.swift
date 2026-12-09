import Foundation
import Testing
@testable import StringHubUI

@Suite struct MarkdownTests {
    @Test func blocks() {
        let md = """
        ---
        title: Daily
        ---
        # Techniques

        Intro line
        continues here.

        ## Legato

        - [[Methods/Book.pdf#p=12|Book › Chapter]]
          wrapped line
        1. First
        - [ ] Open
        - [x] Done
        > Quote
        ---
        | A | B |
        | --- | --- |
        | 1 | 2 |
        ```
        e|--0--|
        ```
        """
        let b = MarkdownParser.parse(md)
        #expect(b.first == .heading(1, "Techniques"))
        #expect(b.contains(.paragraph("Intro line continues here.")))
        #expect(b.contains(.heading(2, "Legato")))
        #expect(b.contains(.item(level: 0, marker: "•", task: nil, text: "[[Methods/Book.pdf#p=12|Book › Chapter]] wrapped line")))
        #expect(b.contains(.item(level: 0, marker: "1.", task: nil, text: "First")))
        #expect(b.contains(.item(level: 0, marker: "", task: false, text: "Open")))
        #expect(b.contains(.item(level: 0, marker: "", task: true, text: "Done")))
        #expect(b.contains(.quote("Quote")))
        #expect(b.contains(.rule))
        #expect(b.contains(.table([["A", "B"], ["1", "2"]])))
        #expect(b.contains(.code("e|--0--|")))
        #expect(!b.contains { if case .paragraph(let p) = $0 { p.contains("title:") } else { false } })
    }

    @Test func wikiAndRelativeLinksStayInTheApp() {
        let a = MarkdownParser.inline("See [[Methods/Book.pdf#p=12|Book › Chapter]] and [etude](Tabs/x.ly) or [web](https://example.com)")
        let links = a.runs.compactMap(\.link).map(\.absoluteString)
        #expect(links.contains("hub:Methods/Book.pdf#p=12"))
        #expect(links.contains("hub:Tabs/x.ly"))
        #expect(links.contains("https://example.com"))
        #expect(String(a.characters).contains("Book › Chapter"))
    }
}
