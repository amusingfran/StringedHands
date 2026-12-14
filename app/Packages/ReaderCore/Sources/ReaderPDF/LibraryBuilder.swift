import Foundation

/// Builds `LibraryItem`s from the file system, the metadata cache and the saved session (no AppKit).
public enum LibraryBuilder {
    public static func baseTitle(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    /// Item with what is already known (without reading the PDF): title = file name if there is no cache entry.
    public static func item(file: ScannedFile, entry: MetadataCache.Entry?, session: SessionState?, lastOpened: Date? = nil) -> LibraryItem {
        let path = file.url.path
        var it = LibraryItem(path: path, documentID: entry?.documentID, title: entry?.title ?? baseTitle(path), author: entry?.author,
                             pageCount: entry?.pageCount ?? session?.pageCount, lastPage: session?.page,
                             lastOpened: lastOpened ?? session?.lastOpened, added: file.created, size: file.size,
                             tags: entry?.tags ?? [], series: entry?.series, publisher: entry?.publisher, identifiers: entry?.identifiers ?? [],
                             hasCover: entry?.hasCover ?? false, isScanned: entry?.scanned, notesCount: entry?.notes)
        if it.title.isEmpty { it.title = baseTitle(path); it.rebuildKey() }
        return it
    }

    /// Valid cache entry (without reading the PDF), with an up-to-date note count: counted again only if
    /// one of its JSON files changed (three `stat` calls); nil if the PDF must be read.
    public static func cachedEntry(_ file: ScannedFile, cache: inout MetadataCache) -> MetadataCache.Entry? {
        let path = file.url.path
        guard var e = cache.entry(path: path, size: file.size, mtime: file.mtime) else { return nil }
        if let id = e.documentID {
            let st = NotesCounter.stamp(documentID: id)
            if e.notes == nil || e.notesStamp != st { e.notes = NotesCounter.count(documentID: id); e.notesStamp = st; cache.set(e, path: path) }
        }
        return e
    }

    /// Reads the PDF (hash, Info, Calibre's metadata.opf: the OPF wins; tags, series, publisher and identifiers,
    /// not the description) and stores the result in the cache. For background use.
    public static func resolve(_ file: ScannedFile, cache: inout MetadataCache, preread: [String: PDFInfoReader.Info?] = [:]) -> MetadataCache.Entry {
        if let e = cachedEntry(file, cache: &cache) { return e }
        let path = file.url.path
        let info: PDFInfoReader.Info?
        if let r = preread[path] { info = r } else { info = PDFInfoReader.readFull(file.url) }
        var title = info?.title, author = info?.author
        var opfMeta = OPFMetadata()
        if let opf = CalibreSidecar.opf(for: file.url), let d = try? Data(contentsOf: opf) {
            opfMeta = OPFParser.parseFull(d)
            title = opfMeta.title ?? title; author = opfMeta.author ?? author
        }
        var e = MetadataCache.Entry(size: file.size, mtime: file.mtime, documentID: DocumentID.hash(of: file.url),
                                    title: title ?? baseTitle(path), author: author, pageCount: info?.pageCount,
                                    tags: opfMeta.tags, series: opfMeta.series, publisher: opfMeta.publisher, identifiers: opfMeta.identifiers,
                                    hasCover: CalibreSidecar.cover(for: file.url) != nil, scanned: info?.scanned)
        if let id = e.documentID { e.notes = NotesCounter.count(documentID: id); e.notesStamp = NotesCounter.stamp(documentID: id) }
        cache.set(e, path: path)
        return e
    }

    /// PDFs in `files` that aren't in the cache, read in batches with the helper (see `PDFInfoReader.readBatch`).
    public static func prereadMisses(_ files: [ScannedFile], cache: inout MetadataCache) -> [String: PDFInfoReader.Info?] {
        let misses = files.filter { cache.entry(path: $0.url.path, size: $0.size, mtime: $0.mtime) == nil }
        return PDFInfoReader.readBatch(misses.map(\.url))
    }

    /// `ScannedFile` for a single path (recents); nil if the file no longer exists.
    public static func scannedFile(path: String) -> ScannedFile? {
        let url = URL(fileURLWithPath: path)
        guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey, .isRegularFileKey]),
              v.isRegularFile == true else { return nil }
        return ScannedFile(url: url, size: Int64(v.fileSize ?? 0), mtime: v.contentModificationDate?.timeIntervalSince1970 ?? 0,
                           created: v.creationDate ?? v.contentModificationDate ?? Date(timeIntervalSince1970: 0))
    }
}
