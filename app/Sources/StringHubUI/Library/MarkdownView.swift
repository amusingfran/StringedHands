import AppKit
import StringHubDesign
import SwiftUI

/// Markdown blocks the reader draws. Enough for the technique map, routines, lessons, journal and
/// notes: headings, paragraphs, nested lists and task lists, quotes, code, rules and simple tables.
enum MDBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    case item(level: Int, marker: String, task: Bool?, text: String)
    case quote(String)
    case code(String)
    case rule
    case table([[String]])
}

enum MarkdownParser {
    static func parse(_ text: String) -> [MDBlock] {
        var out: [MDBlock] = []
        var para: [String] = []
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        // YAML front matter stays in the file, not on screen.
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines = lines[(end + 1)...] }

        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] }
        }
        var i = lines.startIndex
        while i < lines.endIndex {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)
            defer { i += 1 }
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                let fence = String(line.prefix(3))
                var code: [String] = []
                i += 1
                while i < lines.endIndex, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i]); i += 1
                }
                out.append(.code(code.joined(separator: "\n")))
                continue
            }
            if let h = heading(line) { flush(); out.append(h); continue }
            if line.count >= 3, Set(line.replacingOccurrences(of: " ", with: "")).count == 1,
               let c = line.first, "-*_".contains(c) {
                flush(); out.append(.rule); continue
            }
            if line.hasPrefix(">") {
                flush()
                var q = [String(line.dropFirst()).trimmingCharacters(in: .whitespaces)]
                while i + 1 < lines.endIndex, lines[i + 1].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    i += 1
                    q.append(String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                }
                out.append(.quote(q.joined(separator: " ")))
                continue
            }
            if line.hasPrefix("|") {
                flush()
                var rows: [[String]] = [cells(line)]
                while i + 1 < lines.endIndex, lines[i + 1].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    i += 1
                    let r = cells(lines[i])
                    if r.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } && !$0.isEmpty }) { continue }
                    rows.append(r)
                }
                out.append(.table(rows))
                continue
            }
            if let item = listItem(raw) { flush(); out.append(item); continue }
            // A wrapped line of a list item continues it.
            if para.isEmpty, raw.hasPrefix("  "), case .item(let l, let m, let t, let text)? = out.last {
                out[out.count - 1] = .item(level: l, marker: m, task: t, text: text + " " + line)
                continue
            }
            para.append(line)
        }
        flush()
        return out
    }

    static func heading(_ line: String) -> MDBlock? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return .heading(hashes, line.dropFirst(hashes + 1).trimmingCharacters(in: .whitespaces))
    }

    static func listItem(_ raw: String) -> MDBlock? {
        let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let s = raw.trimmingCharacters(in: .whitespaces)
        var marker: String
        var rest: Substring
        if let f = s.first, "-*+".contains(f), s.dropFirst().first == " " {
            marker = "•"; rest = s.dropFirst(2)
        } else {
            let digits = s.prefix { $0.isNumber }
            guard !digits.isEmpty, digits.count <= 3 else { return nil }
            let after = s.dropFirst(digits.count)
            guard let p = after.first, ".)".contains(p), after.dropFirst().first == " " else { return nil }
            marker = "\(digits)."; rest = after.dropFirst(2)
        }
        var task: Bool?
        if rest.hasPrefix("[ ] ") { task = false; rest = rest.dropFirst(4) }
        else if rest.lowercased().hasPrefix("[x] ") { task = true; rest = rest.dropFirst(4) }
        if task != nil { marker = "" }
        return .item(level: indent / 2, marker: marker, task: task, text: String(rest))
    }

    static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Inline Markdown, with `[[path#anchor|label]]` wiki links and relative links turned into
    /// `hub:` links the reader opens inside the app.
    static func inline(_ s: String) -> AttributedString {
        var text = s
        if let re = try? NSRegularExpression(pattern: #"\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#) {
            let ns = text as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let target = ns.substring(with: m.range(at: 1))
                let label = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2))
                    : (target.components(separatedBy: "/").last ?? target).components(separatedBy: "#")[0]
                result += "[\(label)](hub:\(target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.union(["#"])) ?? target))"
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            text = result
        }
        // #tags read as tags, not headings.
        var a = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
        for run in a.runs {
            if let u = run.link, u.scheme == nil {
                a[run.range].link = URL(string: "hub:" + u.absoluteString)
            }
            if run.inlinePresentationIntent?.contains(.code) == true {
                a[run.range].font = .system(size: 14, design: .monospaced)
                a[run.range].backgroundColor = Tokens.surfaceSubtle.color
            }
        }
        return a
    }
}

/// A Markdown file of the practice folder, read inside Stringed Hands. Links to tabs, methods, videos,
/// routines and other notes open in the app; web links open in the browser.
struct MarkdownPage: View {
    @Environment(LibraryModel.self) private var lib
    let path: String
    @State private var blocks: [MDBlock] = []
    @State private var missing = false
    @State private var modified: Date?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HubIcon("doc.plaintext", size: 16, filled: true).foregroundStyle(Tokens.hueTools.color)
                Text(path).font(.hub(TypeScale.small, .medium)).foregroundStyle(Tokens.inkPrimary.color).lineLimit(1).truncationMode(.middle)
                Spacer()
                IconButton(symbol: "pencil", label: "Edit in your Markdown editor") { NSWorkspace.shared.open(lib.url(path)) }
                IconButton(symbol: "folder", label: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([lib.url(path)]) }
            }
            .padding(.horizontal, 16)
            .frame(height: Metrics.headerStrip)
            .background(Tokens.surfacePanel.color.opacity(0.55))
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if missing {
                        Text("This file is no longer in the practice folder.")
                            .font(.hub(TypeScale.body)).foregroundStyle(Tokens.inkMuted.color)
                    }
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in block(b) }
                }
                .textSelection(.enabled)
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 40)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Tokens.surfaceCanvas.color)
        .tint(Tokens.accentSignal.color)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "hub" {
                let raw = url.absoluteString.dropFirst(4).removingPercentEncoding ?? String(url.absoluteString.dropFirst(4))
                let parts = raw.split(separator: "#", maxSplits: 1).map(String.init)
                lib.openPath(resolve(parts[0]), anchor: parts.count > 1 ? parts[1] : nil,
                             inSplit: NSEvent.modifierFlags.contains(.option))
                return .handled
            }
            return .systemAction
        })
        .task(id: path) { load() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in load() }
    }

    /// Links are relative to the practice folder (wiki links) or to this file's folder.
    private func resolve(_ p: String) -> String {
        if FileManager.default.fileExists(atPath: lib.url(p).path) { return p }
        let dir = (path as NSString).deletingLastPathComponent
        let rel = ((dir as NSString).appendingPathComponent(p) as NSString).standardizingPath
        return FileManager.default.fileExists(atPath: lib.url(rel).path) ? rel : p
    }

    private func load() {
        let u = lib.url(path)
        let m = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
        guard let text = try? String(contentsOf: u, encoding: .utf8) else { missing = true; blocks = []; return }
        missing = false
        if m != nil, m == modified, !blocks.isEmpty { return }
        modified = m
        blocks = MarkdownParser.parse(text)
    }

    @ViewBuilder
    private func block(_ b: MDBlock) -> some View {
        switch b {
        case .heading(let l, let t):
            Text(MarkdownParser.inline(t))
                .font(l == 1 ? .hub(24, .semibold) : l == 2 ? .hub(TypeScale.heading, .semibold) : .hub(TypeScale.body, .semibold))
                .padding(.top, l == 1 ? 0 : (l == 2 ? 28 : 18))
                .padding(.bottom, l <= 2 ? 10 : 6)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let t):
            Text(MarkdownParser.inline(t)).font(.hub(TypeScale.body)).lineSpacing(5).padding(.bottom, 12)
        case .item(let level, let marker, let task, let t):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let task {
                    HubCheckbox(done: task)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                        .accessibilityLabel(task ? "Done" : "Not done")
                } else {
                    Text(marker).font(.hub(TypeScale.body)).foregroundStyle(Tokens.inkMuted.color).frame(minWidth: 14, alignment: .trailing)
                }
                Text(MarkdownParser.inline(t)).font(.hub(TypeScale.body)).lineSpacing(4)
                    .foregroundStyle(task == true ? Tokens.inkMuted.color : Tokens.inkPrimary.color)
            }
            .padding(.leading, CGFloat(level) * 20)
            .padding(.bottom, 6)
        case .quote(let t):
            Text(MarkdownParser.inline(t)).font(.hub(TypeScale.body)).foregroundStyle(Tokens.inkMuted.color)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Tokens.washToday.color.opacity(0.5), in: .rect(cornerRadius: Radius.xs))
                .overlay(alignment: .leading) {
                    UnevenRoundedRectangle(topLeadingRadius: Radius.xs, bottomLeadingRadius: Radius.xs)
                        .fill(Tokens.hueToday.color).frame(width: 3)
                }
                .padding(.vertical, 6)
        case .code(let c):
            ScrollView(.horizontal) {
                Text(c).font(.system(size: 14, design: .monospaced)).padding(14).fixedSize()
            }
            .background(Tokens.surfaceSubtle.color, in: .rect(cornerRadius: Radius.sm))
            .padding(.bottom, 12)
        case .rule:
            Hairline().padding(.vertical, 16)
        case .table(let rows):
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    GridRow {
                        ForEach(Array(r.enumerated()), id: \.offset) { _, c in
                            Text(MarkdownParser.inline(c)).font(.hub(i == 0 ? TypeScale.small : TypeScale.body, i == 0 ? .semibold : .regular))
                        }
                    }
                    if i == 0 { Hairline().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .padding(.bottom, 16)
        }
    }
}
