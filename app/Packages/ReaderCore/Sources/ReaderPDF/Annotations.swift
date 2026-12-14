import Foundation
import CoreGraphics
import AppKit
import PDFKit

// MARK: - Record -> PDFKit annotation

public enum AnnotationRenderer {
    /// Our own annotations are recognised by `userName` (= the record id).
    public static func isOurs(_ a: PDFAnnotation) -> UUID? { a.userName.flatMap(UUID.init(uuidString:)) }

    public static func nsColor(_ c: RGBA) -> NSColor { NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a) }

    /// Fixed on-screen size of the note icon (view points), whatever the zoom.
    public static let noteIconSize: CGFloat = 20

    /// Page box of a note's icon for a given zoom: top-left corner fixed, side = 20 screen pt.
    /// The saved record doesn't change (it stays a 20 pt page square).
    public static func noteIconBounds(_ stored: CGRect, scale: CGFloat) -> CGRect {
        let side = noteIconSize / max(scale, 0.01)
        return CGRect(x: stored.minX, y: stored.maxY - side, width: side, height: side)
    }

    /// Resizes the icon of already drawn notes to a new zoom (without recreating the annotations). Returns the pages touched.
    @discardableResult
    public static func resizeNoteIcons(_ records: [AnnotationRecord], in doc: PDFDocument, scale: CGFloat) -> Set<Int> {
        var touched = Set<Int>()
        for r in records where r.kind == .note {
            guard let stored = r.boxes.first?.rect, let page = doc.page(at: r.page),
                  let a = page.annotations.first(where: { $0.userName == r.id.uuidString }) else { continue }
            let b = noteIconBounds(stored, scale: scale)
            if a.bounds != b { a.bounds = b; touched.insert(r.page) }
        }
        return touched
    }

    public static func make(_ r: AnnotationRecord, noteScale: CGFloat = 1) -> PDFAnnotation? {
        let rects = r.boxes.map(\.rect)
        guard let first = rects.first else { return nil }
        let union = rects.dropFirst().reduce(first) { $0.union($1) }
        let a: PDFAnnotation
        switch r.kind {
        case .note:
            a = PDFAnnotation(bounds: noteIconBounds(first, scale: noteScale), forType: .text, withProperties: nil)
            a.contents = r.text
            a.iconType = .note
            a.color = nsColor(r.color.withOpacity(1))
        case .highlight, .underline, .strikeOut:
            let sub: PDFAnnotationSubtype = r.kind == .highlight ? .highlight : (r.kind == .underline ? .underline : .strikeOut)
            a = PDFAnnotation(bounds: union, forType: sub, withProperties: nil)
            a.color = nsColor(r.color)
            a.quadrilateralPoints = rects.flatMap { q -> [NSValue] in
                [CGPoint(x: q.minX, y: q.maxY), CGPoint(x: q.maxX, y: q.maxY), CGPoint(x: q.minX, y: q.minY), CGPoint(x: q.maxX, y: q.minY)]
                    .map { NSValue(point: NSPoint(x: $0.x - union.minX, y: $0.y - union.minY)) }
            }
        }
        a.userName = r.id.uuidString
        return a
    }

    /// Removes our annotations from every page and redraws those in the store.
    public static func sync(_ records: [AnnotationRecord], into doc: PDFDocument, noteScale: CGFloat = 1) {
        for i in 0..<doc.pageCount {
            guard let p = doc.page(at: i) else { continue }
            p.annotations.filter { isOurs($0) != nil }.forEach { p.removeAnnotation($0) }
        }
        for r in records {
            if let p = doc.page(at: r.page), let a = make(r, noteScale: noteScale) { p.addAnnotation(a) }
        }
    }
}

// MARK: - Selection -> records

public enum AnnotationBuilder {
    /// One record per page touched, with one rectangle per text line.
    public static func records(from selection: PDFSelection, in doc: PDFDocument, kind: AnnotationKind, color: RGBA) -> [AnnotationRecord] {
        var byPage: [Int: [CGRect]] = [:]
        for line in selection.selectionsByLine() {
            for p in line.pages {
                let b = line.bounds(for: p)
                if b.width > 0.5, b.height > 0.5 { byPage[doc.index(for: p), default: []].append(b) }
            }
        }
        return byPage.keys.sorted().map { AnnotationRecord(kind: kind, page: $0, boxes: byPage[$0]!, color: color) }
    }

    public static func noteRecord(page: Int, at point: CGPoint, color: RGBA) -> AnnotationRecord {
        AnnotationRecord(kind: .note, page: page, boxes: [CGRect(x: point.x, y: point.y - 20, width: 20, height: 20)], color: color)
    }
}

// MARK: - Exportar copia con anotaciones incrustadas

public enum AnnotationExporter {
    public enum Failure: Error { case cannotOpen, cannotWrite }

    /// Writes a copy of the PDF with the store's annotations; the original isn't modified.
    public static func export(source: URL, records: [AnnotationRecord], to dest: URL) throws {
        guard let doc = PDFDocument(url: source) else { throw Failure.cannotOpen }
        AnnotationRenderer.sync(records, into: doc)
        guard doc.write(to: dest) else { throw Failure.cannotWrite }
    }
}
