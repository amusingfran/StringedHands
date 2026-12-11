import AppKit
import Foundation
import Observation
import PDFKit
import StringHubKit

// ReaderKit (linked for the PDF reader) has its own `LibraryItem`; in this module the name means ours.
public typealias LibraryItem = StringHubKit.LibraryItem

/// What a pane of the centre column shows.
public enum Resource: Hashable, Sendable {
    case today
    case fretboard
    /// Chords, scales, modes and a piano.
    case theory
    case metronome
    case tuner
    case markdown(String)
    case browse(LibrarySection)
    case shelf
    case stats
    case tab(String)
    case method(String, page: Int)
    case video(String, segment: String?)
    case audio(String)
    case routine(String)

    var path: String? {
        switch self {
        case .tab(let p), .method(let p, _), .video(let p, _), .audio(let p), .routine(let p), .markdown(let p): p
        default: nil
        }
    }

    var isVideo: Bool { if case .video = self { true } else { false } }
}

public enum LibrarySection: String, CaseIterable, Identifiable, Sendable {
    case today, routines, tabs, methods, videos, audio, stats
    public var id: String { rawValue }

    var title: String {
        switch self {
        case .today: "Home"
        case .routines: "Routines"
        case .tabs: "Tabs"
        case .methods: "Methods"
        case .videos: "Videos"
        case .audio: "Audio"
        case .stats: "Statistics"
        }
    }

    var symbol: String {
        switch self {
        case .today: "calendar"
        case .routines: "list.number"
        case .tabs: "guitars"
        case .methods: "books.vertical"
        case .videos: "play.rectangle"
        case .audio: "waveform"
        case .stats: "chart.bar.xaxis"
        }
    }
}

extension ItemKind {
    var label: String {
        switch self {
        case .tab: "Tab"
        case .method: "Method"
        case .chapter: "Chapter"
        case .exercise: "Exercise"
        case .video: "Video"
        case .segment: "Segment"
        case .playlist: "Playlist"
        case .routine: "Routine"
        case .journal: "Journal"
        case .note: "Note"
        case .audio: "Audio"
        }
    }

    var symbol: String {
        switch self {
        case .tab: "guitars"
        case .method: "book.closed"
        case .chapter: "list.bullet.indent"
        case .exercise: "bookmark"
        case .video: "play.rectangle"
        case .segment: "scissors"
        case .playlist: "list.and.film"
        case .routine: "list.number"
        case .journal: "calendar"
        case .note: "note.text"
        case .audio: "waveform"
        }
    }
}

/// The library around the player: the index (Rust, SQLite + FTS5), what the centre column shows, the
/// ⌘K panel and the routine runner. No folder watchers: `refresh()` runs when the window becomes
/// active and from the Refresh button.
@MainActor
@Observable
public final class LibraryModel {
    /// The practice-audio player (one track at a time; keeps playing while you browse).
    public let audio = AudioTrackPlayer()
    /// The open tab's recording and its sync points.
    let tabSync = TabSync()
    public let session: SessionStore
    public var hub: HubStore { session.hub }

    public private(set) var store: LibraryStore?
    /// Bumped after every scan or write: lists reload.
    public private(set) var version = 0
    public private(set) var scanning = false

    public var main: Resource = .today { didSet { if main != oldValue { opened(main) } } }
    public var split: Resource?
    public var section: LibrarySection = .tabs
    public var leftResource = false
    public var showSearch = false
    /// Text ⌘K opens with (a #tag from the sidebar), consumed when it appears.
    public var searchSeed: String?
    public var showMarkExercise = false
    public var tagEditing: LibraryItem?
    /// The playlist the open video belongs to, if it was opened from one.
    public var playlist: Playlist?

    /// Guided routine in progress (its steps open their resources).
    public private(set) var running: RoutinePlan?
    public private(set) var runningPath: String?

    /// Last page per method, for the shelf and to reopen where the user left off.
    public private(set) var pages: [String: Int] = UserDefaults.standard.dictionary(forKey: "methodPages") as? [String: Int] ?? [:]
    public private(set) var pageCounts: [String: Int] = [:]
    public private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "recentResources") ?? []

    /// Recents that still exist (files move, the data folder can change).
    var recentExisting: [String] { recent.filter { FileManager.default.fileExists(atPath: url($0).path) } }

    @ObservationIgnored private var openedRoot: String?
    @ObservationIgnored private var lastRefresh = Date.distantPast

    @ObservationIgnored private let indexURL: URL

    /// `indexURL`: where the SQLite index lives (previews and tests use a scratch file).
    public init(session: SessionStore, indexURL: URL? = nil) {
        self.session = session
        self.indexURL = indexURL ?? Self.defaultIndexURL
        session.openResourceName = { [weak self] in self?.resourceName }
        session.onBlockStart = { [weak self] i in self?.openBlock(i) }
        tabSync.bind(session.hub, root: root)
        // One thing plays at a time: a library track stops the tab, and the tab stops the track.
        let hub = session.hub, audio = self.audio, prior = hub.onPlay
        audio.onPlay = { if hub.isPlaying { hub.pause() } }
        hub.onPlay = { audio.pause(); prior?() }
        session.actionOverride = { [weak self] a in
            guard let self else { return false }
            switch a {
            case .playPause where self.audioInFront:
                self.audio.togglePlay()
                return true
            case .goToStart where self.audioInFront:
                self.audio.seek(self.audio.sectionStart ?? 0)
                return true
            case .slower where self.audioInFront:
                self.audio.setSpeed(self.audio.speed - 0.05)
                return true
            case .faster where self.audioInFront:
                self.audio.setSpeed(self.audio.speed + 0.05)
                return true
            case .tap where self.tabSync.tapping:
                self.tabSync.tap()
                return true
            default:
                return false
            }
        }
    }

    public var root: URL { session.dataFolder }
    /// Paths are relative to the data folder; tabs opened from elsewhere keep their absolute path.
    public func url(_ rel: String) -> URL { rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : root.appendingPathComponent(rel) }

    /// The path a file has in the library (relative when it lives in the data folder).
    func relative(_ u: URL) -> String {
        let base = root.standardizedFileURL.path + "/"
        let p = u.standardizedFileURL.path
        return p.hasPrefix(base) ? String(p.dropFirst(base.count)) : p
    }

    /// A tab was opened outside the library views (Finder, Open panel, Recents).
    public func showTab(_ u: URL) {
        let r = Resource.tab(relative(u))
        if main != r { main = r }
    }

    /// The method in the main pane, else in the split pane (for ⌘B).
    public var openMethod: String? {
        if case .method(let p, _) = main { return p }
        if case .method(let p, _) = split { return p }
        return nil
    }

    static var defaultIndexURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("String Hub", isDirectory: true)
            .appendingPathComponent("library.sqlite")
    }

    // MARK: Index

    /// Rescan the data folder (cheap when nothing changed). `force` skips the 2 s debounce.
    public func refresh(force: Bool = false) {
        guard !scanning, force || Date().timeIntervalSince(lastRefresh) > 2 else { return }
        scanning = true
        lastRefresh = Date()
        let rootPath = root.path
        if store == nil || openedRoot != rootPath {
            do {
                store = try LibraryStore.open(root: rootPath, indexPath: indexURL.path)
                openedRoot = rootPath
                createFolders()
            } catch {
                session.message = "Could not open the library index: \(error)"
                scanning = false
                return
            }
        }
        guard let st = store else { scanning = false; return }
        let base = root
        let detect = !UserDefaults.standard.bool(forKey: Self.calibreConfiguredKey)
        Task {
            let scan: ScanResult? = await Task.detached(priority: .utility) {
                // First run: a Calibre library in the usual place is used (Settings › Library changes it).
                if detect, let found = Self.defaultCalibre, let cur = try? st.calibre(), cur.root == nil {
                    return try? st.setCalibre(settings: CalibreSettings(root: found, tags: cur.tags))
                }
                return try? st.refresh()
            }.value
            if detect { UserDefaults.standard.set(true, forKey: Self.calibreConfiguredKey) }
            self.calibre = (try? st.calibre()) ?? self.calibre
            self.calibreBooks = scan?.calibreBooks ?? 0
            self.calibreError = scan?.calibreError
            let need = scan?.needChapters ?? []
            if !need.isEmpty {
                await Task.detached(priority: .utility) {
                    for rel in need {
                        let chapters = Self.outline(of: Self.resolve(rel, in: base))
                        try? st.setChapters(method: rel, chapters: chapters)
                    }
                }.value
            }
            self.scanning = false
            self.version &+= 1
        }
    }

    // MARK: Calibre

    static let calibreConfiguredKey = "calibreConfigured"
    /// The Calibre library in use and the tags that pick its practice books.
    public private(set) var calibre = CalibreSettings(root: nil, tags: [])
    public private(set) var calibreBooks: UInt32 = 0
    public private(set) var calibreError: String?

    nonisolated static var defaultCalibre: String? {
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Calibre Library", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.appendingPathComponent("metadata.db").path) ? u.path : nil
    }

    /// Use another Calibre library (or none) and reindex. Calibre is only ever read.
    public func setCalibre(root: String?, tags: [String]) {
        guard let st = store else { return }
        UserDefaults.standard.set(true, forKey: Self.calibreConfiguredKey)
        let settings = CalibreSettings(root: root, tags: tags)
        scanning = true
        let base = self.root
        Task {
            let scan = await Task.detached(priority: .userInitiated) { try? st.setCalibre(settings: settings) }.value
            self.calibre = (try? st.calibre()) ?? settings
            self.calibreBooks = scan?.calibreBooks ?? 0
            self.calibreError = scan?.calibreError
            let need = scan?.needChapters ?? []
            await Task.detached(priority: .utility) {
                for rel in need { try? st.setChapters(method: rel, chapters: Self.outline(of: Self.resolve(rel, in: base))) }
            }.value
            self.scanning = false
            self.version &+= 1
        }
    }

    nonisolated static func resolve(_ rel: String, in base: URL) -> URL {
        rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : base.appendingPathComponent(rel)
    }

    /// Previews: scan and read outlines on this thread.
    public func refreshNow() {
        refresh(force: true)
        guard let st = store else { return }
        if let scan = try? st.refresh() {
            for rel in scan.needChapters { try? st.setChapters(method: rel, chapters: Self.outline(of: url(rel))) }
            calibre = (try? st.calibre()) ?? calibre
            calibreBooks = scan.calibreBooks
        }
        version &+= 1
    }

    /// Chapters from a PDF's outline (two levels, 1-based pages) or an EPUB's contents (two levels,
    /// 1-based sections). Releases the document before returning.
    nonisolated static func outline(of url: URL) -> [Chapter] {
        if url.pathExtension.lowercased() == "epub" {
            guard let b = try? EpubBook.open(path: url.path) else { return [] }
            return b.toc().filter { $0.depth < 2 }.map { Chapter(title: $0.title, page: $0.section + 1) }
        }
        guard let doc = PDFDocument(url: url), let root = doc.outlineRoot else { return [] }
        var out: [Chapter] = []
        func walk(_ o: PDFOutline, depth: Int) {
            for i in 0..<o.numberOfChildren {
                guard let c = o.child(at: i) else { continue }
                if let page = c.destination?.page, let label = c.label, !label.isEmpty {
                    out.append(Chapter(title: label, page: UInt32(doc.index(for: page) + 1)))
                }
                if depth < 2 { walk(c, depth: depth + 1) }
            }
        }
        walk(root, depth: 1)
        return out
    }

    // MARK: Adding files

    /// Where an added file goes inside the data folder, by extension; nil when the library
    /// does not read that kind of file.
    nonisolated static func destination(for url: URL) -> String? {
        switch url.pathExtension.lowercased() {
        case "gp", "gpx", "gp5", "gp4", "gp3", "ly": return "Tabs"
        case "pdf", "epub": return "Methods"
        case "mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf": return "Audio"
        default: return nil
        }
    }

    /// Copies tabs and methods (files, or every file inside dropped folders) into the data folder
    /// and reindexes. Originals are never moved or changed; a name already taken gets " 2", " 3"…
    @discardableResult
    public func addFiles(_ urls: [URL], into folder: String? = nil) -> Int {
        let fm = FileManager.default
        // Each file with the sub-path it keeps: a dropped folder stays one folder (a book's audio,
        // a set of exercises), named as it was.
        var files: [(URL, String)] = []
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue, let e = fm.enumerator(at: u, includingPropertiesForKeys: nil,
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                let base = u.deletingLastPathComponent().standardizedFileURL.path + "/"
                for case let f as URL in e where Self.destination(for: f) != nil {
                    let rel = f.deletingLastPathComponent().standardizedFileURL.path + "/"
                    files.append((f, rel.hasPrefix(base) ? String(rel.dropFirst(base.count)) : ""))
                }
            } else if Self.destination(for: u) != nil {
                files.append((u, ""))
            }
        }
        var added = 0
        for (f, sub) in files {
            guard let top = Self.destination(for: f) else { continue }
            // Into the folder being browsed when it is of the same kind, else the kind's own folder.
            let base = folder.flatMap { $0 == top || $0.hasPrefix(top + "/") ? $0 : nil } ?? top
            let dir = root.appendingPathComponent(base, isDirectory: true).appendingPathComponent(sub, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if f.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") { continue }
            let stem = f.deletingPathExtension().lastPathComponent, ext = f.pathExtension
            var dest = dir.appendingPathComponent(f.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: dest.path) {
                dest = dir.appendingPathComponent("\(stem) \(n).\(ext)"); n += 1
            }
            if (try? fm.copyItem(at: f, to: dest)) != nil { added += 1 }
        }
        let skipped = urls.isEmpty ? 0 : max(0, urls.count - added)
        if added > 0 {
            refresh(force: true)
            session.message = added == 1 ? "Added 1 file to your library." : "Added \(added) files to your library."
        } else if skipped > 0 {
            session.message = "Nothing added. The library takes Guitar Pro tabs (.gp, .gpx, .gp5), LilyPond exercises (.ly), PDF or EPUB methods and audio (mp3, m4a, wav, aiff, flac)."
        }
        return added
    }

    /// Lets the user pick tabs, methods or whole folders to copy into the library.
    public func presentAddPanel(into folder: String? = nil) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.prompt = "Add to library"
        p.message = "Choose tabs (.gp, .gpx, .gp5, .ly), methods (PDF, EPUB), audio (mp3, m4a, wav…) or whole folders. They are copied into \(root.lastPathComponent); the originals stay where they are."
        if p.runModal() == .OK { addFiles(p.urls, into: folder) }
    }

    /// Import a practice pack: a folder of routines (and their tabs, playlists, notes) someone put together.
    public func presentPackPanel() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Import pack"
        p.message = "Choose a practice pack folder (it has Routines, and maybe Tabs, Playlists or Notes). Its files go into their own folders named after the pack; nothing you have is replaced."
        guard p.runModal() == .OK, let url = p.url else { return }
        do {
            let r = try importPracticePack(folder: url.path, root: root.path)
            refreshNow()
            var msg = "Imported “\(r.title)”: \(r.copied.count) files"
            if !r.skipped.isEmpty { msg += ", \(r.skipped.count) already there (kept yours)" }
            msg += "."
            if !r.missing.isEmpty {
                let names = r.missing.prefix(3).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
                msg += " It also uses \(names)\(r.missing.count > 3 ? " and \(r.missing.count - 3) more" : ""), which you need to add yourself."
            }
            session.message = msg
        } catch {
            session.message = "Could not import the pack: \(error.localizedDescription)"
        }
    }

    // MARK: Folders

    /// A new folder `name` inside `dir` (relative to the data folder). Nil if the name is empty or taken.
    @discardableResult
    public func createFolder(_ name: String, in dir: String) -> String? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        guard !clean.isEmpty, !clean.hasPrefix(".") else { return nil }
        let rel = dir.isEmpty ? clean : "\(dir)/\(clean)"
        let u = root.appendingPathComponent(rel, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: u.path) else {
            session.message = "A folder named “\(clean)” already exists here."
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            version &+= 1
            return rel
        } catch {
            session.message = "Could not create the folder: \(error.localizedDescription)"
            return nil
        }
    }

    /// Moves a library file (and a method's `.exercises.md` beside it) into `dir`, keeping its tags.
    public func move(_ rel: String, to dir: String) {
        guard !rel.hasPrefix("/") else { session.message = "Calibre books stay in Calibre."; return }
        let fm = FileManager.default
        let src = url(rel)
        let name = src.lastPathComponent
        let newRel = "\(dir)/\(name)"
        guard newRel != rel else { return }
        let dst = url(newRel)
        guard !fm.fileExists(atPath: dst.path) else { session.message = "“\(name)” is already in that folder."; return }
        let tags = (try? store?.tagsOf(path: rel)) ?? []
        do {
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: src, to: dst)
            for side in ["exercises.md", "sync.md", "cues.md"] {
                let ex = src.deletingPathExtension().appendingPathExtension(side)
                if fm.fileExists(atPath: ex.path) {
                    try? fm.moveItem(at: ex, to: dst.deletingPathExtension().appendingPathExtension(side))
                }
            }
        } catch {
            session.message = "Could not move “\(name)”: \(error.localizedDescription)"
            return
        }
        if main.path == rel { main = Self.renamed(main, to: newRel) }
        refreshNow()
        if !tags.isEmpty { try? store?.setTags(path: newRel, tags: tags) }
        version &+= 1
    }

    private static func renamed(_ r: Resource, to p: String) -> Resource {
        switch r {
        case .tab: .tab(p)
        case .method(_, let page): .method(p, page: page)
        case .video(_, let s): .video(p, segment: s)
        case .audio: .audio(p)
        case .routine: .routine(p)
        case .markdown: .markdown(p)
        default: r
        }
    }

    /// Folders on disk directly inside `dir` (relative), hidden ones left out.
    func subfolders(of dir: String) -> [String] {
        let u = root.appendingPathComponent(dir, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return names.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .filter { !$0.hasPrefix(".") }
    }

    /// Opens the data folder in Finder.
    public func revealDataFolder() {
        NSWorkspace.shared.activateFileViewerSelecting([root])
    }

    private func createFolders() {
        let fm = FileManager.default
        for f in ["Tabs", "Methods", "Videos", "Audio", "Playlists", "Routines"] {
            let u = root.appendingPathComponent(f, isDirectory: true)
            if !fm.fileExists(atPath: u.path) { try? fm.createDirectory(at: u, withIntermediateDirectories: true) }
        }
    }

    func list(_ kind: ItemKind) -> [LibraryItem] {
        _ = version
        return (try? store?.list(kind: kind)) ?? []
    }

    /// ⌘K: `#tag` lists everything with that tag; anything else is a prefix search.
    func search(_ q: String) -> [LibraryItem] {
        _ = version
        let t = q.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("#") { return (try? store?.tagged(tag: String(t.dropFirst()))) ?? [] }
        return (try? store?.search(query: t, limit: 30)) ?? []
    }

    func write(_ f: (LibraryStore) throws -> Void) {
        guard let st = store else { return }
        do {
            try f(st)
            version &+= 1
        } catch {
            session.message = "\(error)"
        }
    }

    /// Techniques.md: drafted from the books' contents the first time, then opened in the user's
    /// Markdown editor. Its headings become tags on the linked chapters.
    public func openTechniqueMap() {
        let u = root.appendingPathComponent("Techniques.md")
        if !FileManager.default.fileExists(atPath: u.path) {
            write { _ = try $0.draftTechniques() }
        }
        if FileManager.default.fileExists(atPath: u.path) { show(.markdown("Techniques.md")) }
    }

    /// Opens a file of the practice folder (or a Calibre book) where it belongs: tabs, methods, videos,
    /// routines and Markdown inside Stringed Hands; anything else in its own app.
    public func openPath(_ p: String, anchor: String? = nil, inSplit: Bool = false) {
        if p.hasPrefix("http") { if let u = URL(string: p) { NSWorkspace.shared.open(u) }; return }
        let ext = URL(fileURLWithPath: p).pathExtension.lowercased()
        let r: Resource
        if Self.isTab(p) { r = .tab(p) }
        else if ["pdf", "epub"].contains(ext) { r = .method(p, page: Self.page(anchor) ?? pages[p] ?? 1) }
        else if p.hasPrefix("Videos/") { r = .video(p, segment: anchor) }
        else if p.hasPrefix("Routines/") { r = .routine(p) }
        else if ["md", "markdown", "txt"].contains(ext) { r = .markdown(p) }
        else { NSWorkspace.shared.open(url(p)); return }
        show(r, inSplit: inSplit)
    }

    // MARK: Techniques

    /// The `## headings` of Techniques.md, in file order.
    public func techniqueNames() -> [String] {
        guard let t = try? String(contentsOf: root.appendingPathComponent("Techniques.md"), encoding: .utf8) else { return [] }
        return t.split(separator: "\n").compactMap { l in
            l.hasPrefix("## ") ? l.dropFirst(3).trimmingCharacters(in: .whitespaces) : nil
        }
    }

    /// Same rule as the library's tag normaliser: "Sweep picking" → "sweep-picking".
    public static func tagSlug(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: "-").lowercased()
            .filter { !",[]:".contains($0) }
    }

    /// Opens ⌘K listing everything with this technique's tag.
    public func search(tag name: String) {
        searchSeed = "#" + Self.tagSlug(name)
        showSearch = true
    }

    // MARK: Opening

    public func open(_ item: LibraryItem, inSplit: Bool = false) {
        let r: Resource
        switch item.kind {
        case .tab: r = .tab(item.path)
        case .method, .chapter, .exercise: r = .method(item.path, page: Self.page(item.anchor) ?? pages[item.path] ?? 1)
        case .video: r = .video(item.path, segment: nil)
        case .segment: r = .video(item.path, segment: item.anchor)
        case .routine: r = .routine(item.path)
        case .playlist:
            guard let p = try? store?.playlist(path: item.path), let first = p.items.first(where: { !$0.hasPrefix("http") }) else {
                session.message = "This playlist has no saved videos yet."
                return
            }
            playlist = p
            r = .video(first, segment: nil)
        case .journal, .note:
            r = .markdown(item.path)
        case .audio:
            r = .audio(item.path)
        }
        if item.kind != .playlist && item.kind != .video && item.kind != .segment { playlist = nil }
        show(r, inSplit: inSplit)
    }

    /// An audio track is the page in front: Space and the speed keys act on it.
    public var audioInFront: Bool { if case .audio = main { true } else { false } }

    public func show(_ r: Resource, inSplit: Bool = false) {
        if inSplit {
            split = r
            if case .tab(let p) = r { hub.open(url(p)) }
        } else {
            main = r
        }
    }

    static func page(_ anchor: String?) -> Int? {
        guard let a = anchor, a.hasPrefix("p=") else { return nil }
        return Int(a.dropFirst(2))
    }

    /// Side effects of a new main resource: load the tab, remember it, tell free practice.
    private func opened(_ r: Resource) {
        switch r {
        case .tab(let p): if hub.fileURL?.standardizedFileURL != url(p).standardizedFileURL { hub.open(url(p)) }
        case .shelf: section = .methods
        case .stats: section = .stats
        case .browse(let sec): section = sec
        default: break
        }
        if let p = r.path {
            recent.removeAll { $0 == p }
            recent.insert(p, at: 0)
            recent = Array(recent.prefix(8))
            UserDefaults.standard.set(recent, forKey: "recentResources")
        }
        session.resourceOpened()
    }

    /// Free practice logs what the centre column shows.
    var resourceName: String? {
        switch main {
        case .fretboard: "Fretboard trainer"
        case .theory: "Chords & scales"
        case .metronome: "Metronome"
        case .tuner: "Tuner"
        case .markdown(let p): titleOf(p)
        case .method(let p, _): titleOf(p)
        case .video(let p, _): (try? store?.video(path: p))?.title ?? titleOf(p)
        default: nil
        }
    }

    /// Display title: the index's (Calibre titles), else the file name.
    func titleOf(_ rel: String) -> String {
        if rel.hasPrefix("/") {
            if titleVersion != version {
                titles = Dictionary(list(.method).map { ($0.path, $0.title) }, uniquingKeysWith: { a, _ in a })
                titleVersion = version
            }
            if let t = titles[rel] { return t }
        }
        return URL(fileURLWithPath: rel).deletingPathExtension().lastPathComponent
    }
    @ObservationIgnored private var titles: [String: String] = [:]
    @ObservationIgnored private var titleVersion = -1

    func setPage(_ page: Int, of method: String, count: Int) {
        pageCounts[method] = count
        guard pages[method] != page else { return }
        pages[method] = page
        UserDefaults.standard.set(pages, forKey: "methodPages")
        if case .method(let p, _) = main, p == method { /* keep the resource stable while reading */ }
    }

    // MARK: Routines

    public func startRoutine(_ path: String) {
        let plan: RoutinePlan
        do {
            guard let p = try store?.routine(path: path) else { return }
            plan = p
        } catch {
            session.message = "Could not read the routine: \(error)"
            return
        }
        guard !plan.blocks.isEmpty else {
            session.message = "“\(plan.title)” has no blocks. Each block is a line like “1. Warm-up · 10 min”."
            return
        }
        running = plan
        runningPath = path
        UserDefaults.standard.set(path, forKey: "todayRoutine")
        session.startGuided(plan.blocks.map { BlockSpec(title: $0.title, minutes: $0.minutes, resource: $0.title) })
    }

    /// A guided block started: open what it links to and apply its tempo and bars.
    func openBlock(_ i: Int) {
        guard let plan = running, plan.blocks.indices.contains(i), session.view?.title == plan.blocks[i].title else {
            running = nil
            runningPath = nil
            return
        }
        let b = plan.blocks[i]
        session.blockTargetBPM = b.bpm.map { Int($0) }
        if let bpm = b.bpm { session.metronome.bpm = Int(bpm) }
        guard let res = b.resource else { split = nil; return }
        // Method + tab on one line (METHOD §2.3): the method on the left, the tab beside it with the
        // block's tempo and bars.
        if let tab = b.companion, Self.isTab(tab) {
            main = .method(res, page: Self.page(b.anchor) ?? pages[res] ?? 1)
            split = .tab(tab)
            hub.open(url(tab)) { hub in
                if let bpm = b.bpm { hub.setTargetBPM(Double(bpm)) } else { hub.setSpeed(1) }
                if let a = b.barFrom { hub.setLoop(bars: a, to: b.barTo ?? a) } else { hub.clearLoop(); hub.seek(0) }
            }
            return
        }
        split = nil
        if res.hasPrefix("http") {
            session.message = "Block “\(b.title)” links to a web address. Add it to Videos first (paste the link in Library › Videos) and link to its file."
            return
        }
        let ext = URL(fileURLWithPath: res).pathExtension.lowercased()
        if Self.isTab(res) {
            main = .tab(res)
            // Each block starts clean: what it does not set is reset (a previous block may have looped bars).
            hub.open(url(res)) { hub in
                if let bpm = b.bpm { hub.setTargetBPM(Double(bpm)) } else { hub.setSpeed(1) }
                if let a = b.barFrom { hub.setLoop(bars: a, to: b.barTo ?? a) } else { hub.clearLoop(); hub.seek(0) }
            }
        } else if ["pdf", "epub"].contains(ext) {
            main = .method(res, page: Self.page(b.anchor) ?? pages[res] ?? 1)
        } else if res.hasPrefix("Videos/") {
            main = .video(res, segment: b.anchor)
        } else if res.hasPrefix("Routines/") {
            session.message = "A routine cannot contain another routine (block “\(b.title)”)."
        } else {
            openPath(res, anchor: b.anchor)
        }
    }

    static func isTab(_ p: String) -> Bool {
        ["gp", "gpx", "gp5", "gp4", "gp3", "ly"].contains(URL(fileURLWithPath: p).pathExtension.lowercased())
    }

    /// The routine shown in Today: the last one started, else the first one.
    var todayRoutine: String? {
        let all = list(.routine).map(\.path)
        if let saved = UserDefaults.standard.string(forKey: "todayRoutine"), all.contains(saved) { return saved }
        return all.first
    }

    func chooseTodayRoutine(_ path: String) {
        UserDefaults.standard.set(path, forKey: "todayRoutine")
        version &+= 1
    }

    /// Writes `Routines/Example.md` so the format is discoverable.
    func createExampleRoutine() {
        let u = url("Routines/Example.md")
        guard !FileManager.default.fileExists(atPath: u.path) else { show(.routine("Routines/Example.md")); return }
        let text = """
        ---
        title: Example routine
        tags: [technique]
        ---
        # Example routine

        One block per line: number, title, duration, then optional link, tempo, bars and a note,
        separated by “ · ”. Links point inside your Guitar folder.

        1. Warm-up, chromatic 1-2-3-4 · 10 min · 80 bpm
        2. Alternate picking · 15 min · 100 bpm · accents on 1
        3. Song work · 20 min · [[Tabs/Your song.gp]] · bars 13-16 · 90 bpm
        4. Method page · 15 min · [[Methods/Your book.pdf#p=34]]
        5. Free improvisation · 10 min

        """
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
            refresh(force: true)
            show(.routine("Routines/Example.md"))
        } catch {
            session.message = "Could not write the example routine: \(error.localizedDescription)"
        }
    }

    // MARK: Videos

    /// Adds a YouTube link: title, channel and thumbnail from oEmbed (no API key), saved to `Videos/`.
    public func addVideo(_ link: String) async -> String? {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = youtubeId(url: link) else {
            session.message = "That does not look like a YouTube link."
            return nil
        }
        let canonical = "https://www.youtube.com/watch?v=\(id)"
        var title = "YouTube \(id)", channel: String?, thumb: String?
        var comps = URLComponents(string: "https://www.youtube.com/oembed")!
        comps.queryItems = [URLQueryItem(name: "url", value: canonical), URLQueryItem(name: "format", value: "json")]
        do {
            let (data, resp) = try await URLSession.shared.data(from: comps.url!)
            if (resp as? HTTPURLResponse)?.statusCode == 200,
               let j = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                title = (j["title"] as? String) ?? title
                channel = j["author_name"] as? String
                thumb = j["thumbnail_url"] as? String
            } else {
                session.message = "YouTube did not describe this video (private, removed or not embeddable). It was saved with its id; you can rename it."
            }
        } catch {
            session.message = "No connection: the video was saved with its id and will play once you are online."
        }
        let v = VideoFile(url: canonical, title: title, channel: channel, thumbnail: thumb, tags: [], segments: [], notes: "")
        var saved: String?
        write { saved = try $0.saveVideo(path: nil, video: v) }
        if let saved { show(.video(saved, segment: nil)) }
        return saved
    }
}
