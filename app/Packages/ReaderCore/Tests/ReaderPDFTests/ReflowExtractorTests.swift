import Testing
import Foundation
import AppKit
import PDFKit
import CoreText
import CoreGraphics
import ReaderPDF

@Suite struct ReflowExtractorTests {
    static let body = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
    static let heading = CTFontCreateWithName("Helvetica-Bold" as CFString, 16, nil)

    /// Draws a line with CoreText at `x`, `y` (baseline) and returns its width.
    @discardableResult
    static func draw(_ ctx: CGContext, _ s: String, x: CGFloat, y: CGFloat, font: CTFont = body) -> CGFloat {
        let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.black])
        let l = CTLineCreateWithAttributedString(a)
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(l, ctx)
        var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
        return CGFloat(CTLineGetTypographicBounds(l, &asc, &desc, &lead))
    }

    /// Width of a line in the given font, without drawing it.
    static func measure(_ s: String, font: CTFont = body) -> CGFloat {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font]))
        var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
        return CGFloat(CTLineGetTypographicBounds(l, &asc, &desc, &lead))
    }

    /// 612×792 page with whatever `content` draws.
    static func makeDoc(_ content: (CGContext) -> Void) throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try #require(CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        content(ctx)
        ctx.endPDFPage(); ctx.closePDF()
        return try #require(PDFDocument(data: data as Data))
    }

    static let para1 = [
        "primera linea del parrafo uno con texto suficiente",
        "segunda linea del mismo parrafo uno con mas palabras",
        "tercera linea que cierra el parrafo uno aqui",
    ]
    static let para2 = [
        "primera linea del parrafo dos con texto suficiente",
        "segunda linea del mismo parrafo dos con mas palabras",
        "tercera linea que cierra el parrafo dos aqui",
    ]
    static let equationBaseline: CGFloat = 560

    /// One column: title, two 3-line paragraphs separated by a gap, a centred equation with its label
    /// in the right margin on the same baseline, and a final prose line.
    static func makeArticle() throws -> PDFDocument {
        try Self.makeDoc { ctx in
            draw(ctx, "1 Introduccion general", x: 72, y: 730, font: heading)
            for (i, s) in para1.enumerated() { draw(ctx, s, x: 72, y: 700 - CGFloat(i) * 16) }
            for (i, s) in para2.enumerated() { draw(ctx, s, x: 72, y: 630 - CGFloat(i) * 16) }
            // Centred equation (axis at x = 306) and label against the right margin (x = 540)
            draw(ctx, "x = y + z", x: 306 - measure("x = y + z") / 2, y: equationBaseline)
            draw(ctx, "(3.14)", x: 540 - measure("(3.14)"), y: equationBaseline)
            draw(ctx, "y la ultima linea de prosa tras la ecuacion del texto", x: 72, y: 530)
        }
    }

    @Test func linesAreReturnedTopToBottom() throws {
        let page = try #require(try Self.makeArticle().page(at: 0))
        let ls = ReflowExtractor.lines(of: page)
        let texts = ls.map(\.text)
        #expect(texts.contains { $0.contains("x = y + z") })
        // Orden: de arriba abajo
        #expect(zip(ls, ls.dropFirst()).allSatisfy { $0.y + $0.height >= $1.y + $1.height })
        // The lines of each paragraph appear in order
        let i1 = texts.firstIndex { $0.contains("primera linea del parrafo uno") }
        let i3 = texts.firstIndex { $0.contains("tercera linea que cierra el parrafo uno") }
        #expect(i1 != nil && i3 != nil && i1! < i3!)
    }

    @Test func blocksHaveParagraphsAndEquationCrop() throws {
        let page = try #require(try Self.makeArticle().page(at: 0))
        let bs = ReflowExtractor.blocks(of: page)
        let paragraphs = bs.compactMap { b -> String? in
            if case let .paragraph(s) = b { return s }
            return nil
        }
        // Two paragraphs, in reading order
        #expect(paragraphs.count >= 2)
        let a = paragraphs.firstIndex { $0.contains("parrafo uno") }
        let b = paragraphs.firstIndex { $0.contains("parrafo dos") }
        #expect(a != nil && b != nil && a! < b!)
        // A crop containing the equation's baseline
        let crops = bs.compactMap { b -> (y: Double, h: Double)? in
            if case let .crop(_, y, _, h) = b { return (y: y, h: h) }
            return nil
        }
        let eq = Double(Self.equationBaseline)
        #expect(crops.contains { $0.y <= eq && eq <= $0.y + $0.h })
    }

    @Test func hasInkOnTextButNotOnEmptyMargin() throws {
        let page = try #require(try Self.makeArticle().page(at: 0))
        #expect(ReflowExtractor.hasInk(page: page, rect: CGRect(x: 60, y: 695, width: 480, height: 20)))
        #expect(!ReflowExtractor.hasInk(page: page, rect: CGRect(x: 0, y: 0, width: 40, height: 40)))
    }

    @Test func pageWithoutTextLayerHasNoBlocks() throws {
        let page = try #require(try Self.makeDoc { ctx in
            // Only a filled rectangle: no text layer
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: 100, y: 100, width: 300, height: 200))
        }.page(at: 0))
        #expect(ReflowExtractor.blocks(of: page).isEmpty)
        #expect(ReflowExtractor.lines(of: page).isEmpty)
    }
}
