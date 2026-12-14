import Foundation
import PDFKit
import Vision
import CoreGraphics
import CoreText
import AppKit

public protocol Cancellable: AnyObject { func cancel() }

/// Request token: `cancel()` keeps it from starting and, if already recognising, cancels the Vision request.
public final class OCRToken: Cancellable {
    private let lock = NSLock()
    private var flag = false
    private var onCancel: (() -> Void)?
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    public func cancel() {
        lock.lock(); flag = true; let f = onCancel; lock.unlock()
        f?()
    }
    fileprivate func setHandler(_ f: (() -> Void)?) { lock.lock(); onCancel = f; lock.unlock() }
}

/// Optional, on-demand OCR of ONE page at a time (decision D6). It never walks the book on its own.
/// A serial utility queue with its OWN PDFDocument(url:) (never the interface's one off the main thread), which is
/// released after 30 s idle; at most one recognition at a time. Result in memory (LRU of 5 pages) and in
/// `~/Library/Caches/Reader/ocr/<documentID>/<page>.json` (0-based page), with a 200 MB disk cap.
public final class PageOCR {
    public static let defaultsKey = "ocrEnabled"
    /// "Recognise text in scanned pages" preference; off by default.
    public static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: defaultsKey) }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }
    public static var defaultCacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Reader/ocr", isDirectory: true)
    }

    private let url: URL
    private let documentID: String?
    private let root: URL
    private let capBytes: Int, targetBytes: Int
    private let queue = DispatchQueue(label: "reader.ocr", qos: .utility)
    // Estado protegido por `lock` (lo leen varios hilos)
    private let lock = NSLock()
    private var memory = OCRMemoryLRU(capacity: 5)
    // Solo dentro de `queue`
    private var own: PDFDocument?
    private var idleWork: DispatchWorkItem?
    private var scannedMemo: [Int: Bool] = [:]
    private var writes = 0
    /// Last recognition duration (ms); for measurements.
    public private(set) var lastMillis = 0

    public init(url: URL, documentID: String?, cacheRoot: URL? = nil, capBytes: Int = OCRCachePolicy.capBytes, targetBytes: Int = OCRCachePolicy.targetBytes) {
        self.url = url; self.documentID = documentID; root = cacheRoot ?? Self.defaultCacheRoot
        self.capBytes = capBytes; self.targetBytes = targetBytes
    }

    // MARK: Cache (never recognises)

    private func fileURL(_ page: Int) -> URL? { documentID.map { root.appendingPathComponent($0, isDirectory: true).appendingPathComponent("\(page).json") } }

    /// Already saved result (memory or disk) or nil. Never recognises: used by the Notes panel.
    public func cachedLines(for page: Int) -> [OCRLine]? {
        lock.lock(); let m = memory.get(page); lock.unlock()
        if let m { return m }
        guard let f = fileURL(page), let d = try? Data(contentsOf: f),
              let p = try? JSONDecoder().decode(OCRPage.self, from: d), p.version == OCRPage.currentVersion else { return nil }
        lock.lock(); memory.put(page, p.lines); lock.unlock()
        return p.lines
    }

    private func store(_ page: Int, _ lines: [OCRLine]) {
        lock.lock(); memory.put(page, lines); lock.unlock()
        guard let f = fileURL(page) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(OCRPage(page: page, lines: lines)) { try? d.write(to: f, options: .atomic) }
        writes += 1
        if writes == 1 || writes % 25 == 0 { enforceCap() }
    }

    /// If the cache exceeds the cap, deletes the least recently modified book folders (the current one last) down to ~150 MB.
    func enforceCap() {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else { return }
        var folders: [OCRCachePolicy.Folder] = []
        for d in dirs {
            let mod = (try? d.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            var bytes = 0
            for f in (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.fileSizeKey])) ?? [] {
                bytes += (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            }
            folders.append(.init(name: d.lastPathComponent, bytes: bytes, modified: mod))
        }
        for n in OCRCachePolicy.foldersToDelete(folders, cap: capBytes, target: targetBytes, keep: documentID) {
            try? fm.removeItem(at: root.appendingPathComponent(n, isDirectory: true))
        }
    }

    // MARK: Documento propio (solo en `queue`)

    private var doc: PDFDocument? {
        idleWork?.cancel()
        if own == nil { own = PDFDocument(url: url) }
        let w = DispatchWorkItem { [weak self] in self?.own = nil; self?.idleWork = nil; MemoryRelief.trim() }
        idleWork = w
        queue.asyncAfter(deadline: .now() + 30, execute: w)
        return own
    }

    /// Does the page lack a text layer? (only those are recognised). Memoised; on the queue.
    private func isScannedOnQueue(_ page: Int) -> Bool {
        if let m = scannedMemo[page] { return m }
        guard let p = doc?.page(at: page) else { return false }
        let r = !RegionRenderer.hasTextLayer(p)
        if scannedMemo.count >= 1024 { scannedMemo.removeAll() }
        scannedMemo[page] = r
        return r
    }

    public func pageCount() -> Int { queue.sync { doc?.pageCount ?? 0 } }
    /// Bloqueante: no llamar desde el hilo principal.
    public func isScanned(page: Int) -> Bool { queue.sync { isScannedOnQueue(page) } }

    // MARK: Reconocimiento (en la cola)

    private func recognize(_ page: Int, token: OCRToken?) -> [OCRLine]? {
        if let c = cachedLines(for: page) { return c }
        guard token?.isCancelled != true else { return nil }
        let t0 = Date()
        // With the `readerocr` helper, the Vision model lives outside the app and is freed on exit (30 s idle).
        // Cancelling does NOT kill the helper: the app drops the result and the helper finishes the page and caches it.
        if let exe = Self.helperExecutable, helperCrashes < 2 {
            switch viaHelper(exe, page) {
            case .lines(let l): lastMillis = Int(Date().timeIntervalSince(t0) * 1000); return l
            case .failed: return nil                      // the page failed (or the watchdog fired): retryable, without repeating it in-process
            case .unavailable: if token?.isCancelled == true { return nil }     // didn't start or crashed: fall back to the in-process engine
            }
        }
        if token?.isCancelled == true { return nil }
        guard let p = doc?.page(at: page) else { return nil }
        publish(.warming); defer { publish(.idle) }
        OCREngine.warmUp()
        guard token?.isCancelled != true else { return nil }
        publish(.recognizing(page))
        var result = autoreleasepool { OCREngine.recognize(page: p, token: token) }
        if result == nil, token?.isCancelled != true {
            result = autoreleasepool { OCREngine.recognize(page: p, token: token) }
        }
        // A blank page can be saved. A Vision error must allow another attempt.
        guard let lines = result, token?.isCancelled != true else { return nil }
        lastMillis = Int(Date().timeIntervalSince(t0) * 1000)
        let sorted = OCRText.readingOrder(lines)
        store(page, sorted)
        return sorted
    }

    // MARK: Ayudante (proceso aparte)
    /// `readerocr` next to the executable (`.build/<cfg>/`, `Contents/MacOS`) or in `Contents/Helpers`; nil in tests.
    static var helperExecutable: URL? {
        guard ProcessInfo.processInfo.environment["READER_OCR_INPROCESS"] == nil, let exe = Bundle.main.executableURL else { return nil }
        let dir = exe.deletingLastPathComponent()
        for u in [dir.appendingPathComponent("readerocr"), dir.deletingLastPathComponent().appendingPathComponent("Helpers/readerocr")]
        where FileManager.default.isExecutableFile(atPath: u.path) { return u }
        return nil
    }
    private var helper: OCRHelperProcess?
    private var helperIdle: DispatchWorkItem?
    private var helperCrashes = 0
    /// Watchdog: a single request past this kills the (hung) helper. Normal: 0.3 s per page.
    static var watchdogSeconds: Double = 180

    private enum HelperResult { case lines([OCRLine]), failed, unavailable }

    // State observers (preparing Vision / recognising page N); notified on the main thread.
    private var observers: [UUID: @MainActor (OCRPhase) -> Void] = [:]
    private var phase = OCRPhase.idle
    /// Registers a phase observer; the returned token removes it when cancelled. Call on the main thread.
    public func observePhase(_ f: @escaping @MainActor (OCRPhase) -> Void) -> Cancellable {
        let id = UUID()
        lock.lock(); observers[id] = f; let p = phase; lock.unlock()
        MainActor.assumeIsolated { f(p) }
        let t = OCRToken()
        t.setHandler { [weak self] in self?.lock.lock(); self?.observers[id] = nil; self?.lock.unlock() }
        return t
    }
    private func publish(_ p: OCRPhase) {
        lock.lock(); guard phase != p else { lock.unlock(); return }
        phase = p; let obs = Array(observers.values); lock.unlock()
        DispatchQueue.main.async { MainActor.assumeIsolated { obs.forEach { $0(p) } } }
    }

    /// Starts the helper now (so its preparation overlaps with what the user does). Idempotent; non-blocking.
    /// Only with OCR enabled: called at the start of a selection, when opening reflowable text and on search.
    public func prewarm() {
        guard PageOCR.enabled, let exe = Self.helperExecutable else { return }
        queue.async { [self] in
            guard helperCrashes < 2 else { return }
            helperIdle?.cancel()
            if helper == nil || helper?.isRunning != true { startHelper(exe) }
            scheduleHelperIdle()
        }
    }

    private func startHelper(_ exe: URL) {
        helper = OCRHelperProcess(exe: exe) { [weak self] m in
            guard let self else { return }
            self.lock.lock(); let cur = self.phase; self.lock.unlock()
            self.publish(cur.after(m))
        }
        if helper == nil { helperCrashes += 1 } else { publish(.warming) }
    }

    private func scheduleHelperIdle() {
        // A single idle job: after 30 s without requests the process exits and its memory goes back to the system
        let w = DispatchWorkItem { [weak self] in self?.helper?.terminate(); self?.helper = nil; self?.publish(.idle) }
        helperIdle = w
        queue.asyncAfter(deadline: .now() + 30, execute: w)
    }

    private func viaHelper(_ exe: URL, _ page: Int) -> HelperResult {
        helperIdle?.cancel()
        if helper == nil || helper?.isRunning != true { startHelper(exe) }
        guard let h = helper else { return .unavailable }
        let out = fileURL(page) ?? FileManager.default.temporaryDirectory.appendingPathComponent("reader-ocr-\(getpid())-\(page).json")
        try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Watchdog without polling: a single DispatchWorkItem (the queue is blocked on the request, so it lives elsewhere)
        let dog = DispatchWorkItem { h.killedByWatchdog = true; h.terminate() }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.watchdogSeconds, execute: dog)
        let r = h.request(path: url.path, page: page, out: out.path)
        dog.cancel()
        scheduleHelperIdle()
        switch r {
        case .done: break
        case .failed: publish(.idle); return .failed
        case .eof:
            helper = nil; publish(.idle)
            if h.killedByWatchdog { return .failed }
            helperCrashes += 1
            return .unavailable
        }
        defer { if fileURL(page) == nil { try? FileManager.default.removeItem(at: out) } }
        guard let d = try? Data(contentsOf: out), let pg = try? JSONDecoder().decode(OCRPage.self, from: d), pg.version == OCRPage.currentVersion else { return .failed }
        lock.lock(); memory.put(page, pg.lines); lock.unlock()
        writes += 1
        if writes == 1 || writes % 25 == 0 { enforceCap() }
        return .lines(pg.lines)
    }

    /// Terminates the helper (when closing the app or the document).
    public func shutdown() { queue.sync { helperIdle?.cancel(); helper?.terminate(); helper = nil; own = nil }; publish(.idle) }

    /// Recognises (or reads from cache) page `page` (0-based). `completion` is called on the main thread; never if cancelled.
    /// Only recognises pages without a text layer: one with text returns [] without work. A failure also gives [].
    @discardableResult
    public func text(for page: Int, completion: @escaping @MainActor ([OCRLine]) -> Void) -> Cancellable {
        textResult(for: page) { completion($0 ?? []) }
    }

    /// Like `text(for:)`, but tells failure (nil: the helper failed or timed out) from "no text" ([]); failure is retryable.
    @discardableResult
    public func textResult(for page: Int, completion: @escaping @MainActor ([OCRLine]?) -> Void) -> Cancellable {
        let token = OCRToken()
        queue.async { [self] in
            guard !token.isCancelled else { return }
            let r: [OCRLine]?
            if let c = cachedLines(for: page) { r = c }
            else if isScannedOnQueue(page) { r = recognize(page, token: token) }
            else { r = [] }
            guard !token.isCancelled else { return }
            DispatchQueue.main.async { if !token.isCancelled { MainActor.assumeIsolated { completion(r) } } }
        }
        return token
    }

    /// Blocking variant for background work (refprobe, tests): don't call from the main thread.
    public func textBlocking(page: Int) -> [OCRLine] {
        queue.sync { cachedLines(for: page) ?? (isScannedOnQueue(page) ? (recognize(page, token: nil) ?? []) : []) }
    }

    /// Forces recognition even if the page has text (diagnostics only).
    public func recognizeForced(page: Int) -> [OCRLine] { queue.sync { recognize(page, token: nil) ?? [] } }

    // MARK: Page-by-page search

    /// Walks the scanned pages from `start` onward (wrapping) looking for `query`: each page is a separate job
    /// on the serial queue, so a user request (select, cite) slips in between two pages.
    /// Cancellable (the page in progress finishes in the helper and stays cached). Pages with text are skipped.
    /// `progress(page, seen, total)` is reported before recognising an unsaved page and every 16 pages read from cache.
    /// A failing page is skipped (not retried in this pass).
    @discardableResult
    public func search(query: String, from start: Int, count: Int,
                       progress: @escaping @MainActor (Int, Int, Int) -> Void,
                       hits: @escaping @MainActor (Int, [CGRect]) -> Void,
                       done: @escaping @MainActor () -> Void) -> Cancellable {
        let token = OCRToken()
        func step(_ k: Int) {
            queue.async { [self] in
                var k = k
                while k < count, !token.isCancelled {
                    let page = (start + k) % count
                    let cached = cachedLines(for: page)
                    guard cached != nil || isScannedOnQueue(page) else { k += 1; continue }
                    if cached == nil || k % 16 == 0 {
                        let seen = k
                        DispatchQueue.main.async { if !token.isCancelled { MainActor.assumeIsolated { progress(page, seen, count) } } }
                    }
                    let lines = cached ?? recognize(page, token: token) ?? []
                    if token.isCancelled { return }
                    let m = OCRText.matches(in: lines, query: query).map(\.rect)
                    if !m.isEmpty { DispatchQueue.main.async { if !token.isCancelled { MainActor.assumeIsolated { hits(page, m) } } } }
                    step(k + 1); return
                }
                guard !token.isCancelled else { return }
                DispatchQueue.main.async { if !token.isCancelled { MainActor.assumeIsolated { done() } } }
            }
        }
        step(0)
        return token
    }
}

/// `readerocr` process (protocol in `Sources/readerocr/main.swift`). Only used from the `PageOCR` queue;
/// `terminate()` may be called from any thread (watchdog, idle, shutdown). Never called when cancelling a request.
final class OCRHelperProcess {
    enum Outcome { case done, failed, eof }
    private let proc = Process()
    private let input = Pipe(), output = Pipe()
    private var buffer = Data()
    private let onMessage: (OCRHelperMessage) -> Void
    var killedByWatchdog = false
    var isRunning: Bool { proc.isRunning }

    init?(exe: URL, onMessage: @escaping (OCRHelperMessage) -> Void) {
        self.onMessage = onMessage
        proc.executableURL = exe
        proc.standardInput = input; proc.standardOutput = output; proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { return nil }
    }

    /// Reads the next recognisable line; nil at EOF (the process exited).
    private func nextMessage() -> OCRHelperMessage? {
        while true {
            if let nl = buffer.firstIndex(of: 10) {
                let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...nl)
                if let m = OCRHelperMessage.parse(line) { onMessage(m); return m }
                continue
            }
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return nil }
            buffer.append(chunk)
        }
    }

    func request(path: String, page: Int, out: String) -> Outcome {
        guard proc.isRunning, let d = "\(path)\t\(page)\t\(out)\n".data(using: .utf8) else { return .eof }
        do { try input.fileHandleForWriting.write(contentsOf: d) } catch { return .eof }
        while let m = nextMessage() {
            if m == .done(page) { return .done }
            if m == .fail(page) { return .failed }
        }
        return .eof
    }

    func terminate() {
        if proc.isRunning { proc.terminate() }
        try? input.fileHandleForWriting.close()
    }
    deinit { terminate() }
}

/// Render + Vision for a page: shared by the app (without helper) and `readerocr`.
public enum OCREngine {
    static let maxSide: CGFloat = 2600, targetScale: CGFloat = 2
    private static let warmUpLock = NSLock()
    private static var didWarmUp = false

    /// Test recognition (one drawn word) so Vision prepares its model before the first real page.
    public static func warmUp() {
        warmUpLock.lock(); defer { warmUpLock.unlock() }
        guard !didWarmUp else { return }
        autoreleasepool {
            let w = 400, h = 120
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let str = NSAttributedString(string: "Quantum theory", attributes: [.font: NSFont.systemFont(ofSize: 48), .foregroundColor: NSColor.black])
            ctx.textPosition = CGPoint(x: 10, y: 40); CTLineDraw(CTLineCreateWithAttributedString(str), ctx)
            guard let img = ctx.makeImage() else { return }
            let req = makeRequest()
            _ = try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
        }
        didWarmUp = true
    }

    static func makeRequest() -> VNRecognizeTextRequest {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["en-US", "es-ES"]
        req.usesLanguageCorrection = true
        return req
    }

    public static func recognize(page p: PDFPage, token: OCRToken? = nil) -> [OCRLine]? {
        let cb = p.bounds(for: .cropBox)
        let rot = PageGeometry.rotation(p)
        let ds = PageGeometry.displaySize(cb, rotation: rot)
        guard ds.width > 1, ds.height > 1 else { return [] }
        let s = min(targetScale, maxSide / max(ds.width, ds.height))
        let w = Int(ceil(ds.width * s)), h = Int(ceil(ds.height * s))
        var lines: [OCRLine] = []
        var failed = false
        autoreleasepool {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { failed = true; return }
            ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: s, y: s)
            p.draw(with: .cropBox, to: ctx)
            guard let img = ctx.makeImage() else { failed = true; return }
            let req = makeRequest()
            token?.setHandler { req.cancel() }
            defer { token?.setHandler(nil) }
            guard token?.isCancelled != true else { failed = true; return }
            do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) } catch { failed = true; return }
            for o in req.results ?? [] {
                guard let c = o.topCandidates(1).first else { continue }
                let t = c.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty { continue }
                let b = o.boundingBox       // normalised, origin bottom-left, in the already rotated space
                let d = CGRect(x: b.minX * ds.width, y: b.minY * ds.height, width: b.width * ds.width, height: b.height * ds.height)
                lines.append(OCRLine(text: t, rect: PageGeometry.toPage(d, cb: cb, rotation: rot), confidence: c.confidence))
            }
        }
        return failed || token?.isCancelled == true ? nil : lines
    }
}
