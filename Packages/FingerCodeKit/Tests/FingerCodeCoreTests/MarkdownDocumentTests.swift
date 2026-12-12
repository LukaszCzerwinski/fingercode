import Testing

@testable import FingerCodeCore

@Suite struct MarkdownDocumentTests {
    @Test func aPipeTableBecomesOneBlockWithEvenRows() {
        let text = """
            Intro

            | Name | Size |
            |------|-----:|
            | a \\| b | 1 |
            | c |
            After
            """
        #expect(
            MarkdownBlock.parse(text) == [
                .paragraph("Intro"), .table(header: ["Name", "Size"], rows: [["a | b", "1"], ["c", ""]]),
                .paragraph("After"),
            ])
    }

    @Test func aLineWithPipesButNoSeparatorStaysProse() {
        #expect(MarkdownBlock.parse("a | b\nc | d") == [.paragraph("a | b\nc | d")])
    }

    @Test func taskItemsImagesAndFrontMatter() {
        let text = """
            ---
            title: Notes
            ---
            # Plan
            - [ ] write
            - [x] read
            - plain
            ![Diagram](docs/flow.png "Flow")
            ![not an image](a) trailing
            """
        #expect(
            MarkdownBlock.parse(text) == [
                .code(language: "yaml", text: "title: Notes"), .heading(level: 1, text: "Plan"),
                .listItem(marker: "☐", indent: 0, text: "write"), .listItem(marker: "☑", indent: 0, text: "read"),
                .listItem(marker: "•", indent: 0, text: "plain"), .image(alt: "Diagram", source: "docs/flow.png"),
                .paragraph("![not an image](a) trailing"),
            ])
    }

    @Test func aRuleAtTheTopWithoutAClosingRuleIsNotFrontMatter() {
        #expect(MarkdownBlock.parse("---\ntext") == [.rule, .paragraph("text")])
    }
}
