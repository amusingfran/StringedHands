import Foundation
import PDFKit
import Vision
import CoreGraphics
import CoreText
import AppKit

public protocol Cancellable: AnyObject { func cancel() }

/// Token de una petición: `cancel()` evita que empiece y, si ya está reconociendo, cancela la petición de Vision.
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

/// OCR opcional y bajo demanda de UNA página cada vez (decisión D6). Nunca recorre el libro por su cuenta.
/// Una cola serie de utilidad con su PROPIO PDFDocument(url:) (nunca el de la interfaz fuera del hilo principal), que se
/// suelta tras 30 s sin trabajo; como mucho un reconocimiento a la vez. Resultado en memoria (LRU de 5 páginas) y en
/// `~/Library/Caches/Reader/ocr/<documentID>/<página>.json` (página en base 0), con tope de disco de 200 MB.
public final class PageOCR {
    public static let defaultsKey = "ocrEnabled"
    /// Preferencia «Reconocer texto en páginas escaneadas»; apagada por defecto.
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
    /// Última duración de un reconocimiento (ms); para mediciones.
    public private(set) var lastMillis = 0

    public init(url: URL, documentID: String?, cacheRoot: URL? = nil, capBytes: Int = OCRCachePolicy.capBytes, targetBytes: Int = OCRCachePolicy.targetBytes) {
        self.url = url; self.documentID = documentID; root = cacheRoot ?? Self.defaultCacheRoot
        self.capBytes = capBytes; self.targetBytes = targetBytes
    }

    // MARK: Caché (sin reconocer nunca)

    private func fileURL(_ page: Int) -> URL? { documentID.map { root.appendingPathComponent($0, isDirectory: true).appendingPathComponent("\(page).json") } }

    /// Resultado ya guardado (memoria o disco) o nil. No reconoce nunca: lo usa el panel de Notas.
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

    /// Si la caché pasa del tope, borra las carpetas de libros modificadas hace más tiempo (el actual el último) hasta ~150 MB.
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

    /// ¿La página no tiene capa de texto? (solo se reconocen esas). Memoizado; en la cola.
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
        // Con el ayudante `readerocr` el modelo de Vision vive fuera de la app y se libera al terminar (30 s de reposo).
        // Cancelar NO mata al ayudante: la app descarta el resultado y él termina la página y la deja en la caché.
        if let exe = Self.helperExecutable, helperCrashes < 2 {
            switch viaHelper(exe, page) {
            case .lines(let l): lastMillis = Int(Date().timeIntervalSince(t0) * 1000); return l
            case .failed: return nil                      // la página falló (o venció el vigilante): reintentable, sin repetirla en proceso
            case .unavailable: if token?.isCancelled == true { return nil }     // no arrancó o cayó: se recurre al motor en proceso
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
        // Una página en blanco se puede guardar. Un error de Vision debe admitir otro intento.
        guard let lines = result, token?.isCancelled != true else { return nil }
        lastMillis = Int(Date().timeIntervalSince(t0) * 1000)
        let sorted = OCRText.readingOrder(lines)
        store(page, sorted)
        return sorted
    }

    // MARK: Ayudante (proceso aparte)
    /// `readerocr` junto al ejecutable (`.build/<cfg>/`, `Contents/MacOS`) o en `Contents/Helpers`; nil en las pruebas.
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
    /// Vigilante: una sola petición que pase de esto mata al ayudante (colgado). Normal: 0,3 s por página.
    static var watchdogSeconds: Double = 180

    private enum HelperResult { case lines([OCRLine]), failed, unavailable }

    // Observadores del estado (preparando Vision / reconociendo página N); se avisa en el hilo principal.
    private var observers: [UUID: @MainActor (OCRPhase) -> Void] = [:]
    private var phase = OCRPhase.idle
    /// Registra un observador de la fase; el token devuelto lo quita al cancelarse. Llamar en el hilo principal.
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

    /// Arranca el ayudante ya (para que su preparación se solape con lo que hace el usuario). Idempotente; no bloquea.
    /// Solo con el OCR activado: lo llaman el inicio de una selección, la apertura del texto reajustable y la búsqueda.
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
        // Un solo trabajo de reposo: a los 30 s sin peticiones el proceso termina y su memoria vuelve al sistema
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
        // Vigilante sin sondeo: un único DispatchWorkItem (la cola está bloqueada en la petición, por eso va en otra)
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

    /// Termina el ayudante (al cerrar la app o el documento).
    public func shutdown() { queue.sync { helperIdle?.cancel(); helper?.terminate(); helper = nil; own = nil }; publish(.idle) }

    /// Reconoce (o lee de la caché) la página `page` (base 0). `completion` se llama en el hilo principal; nunca si se canceló.
    /// Solo reconoce páginas sin capa de texto: en una con texto devuelve [] sin trabajar. Un fallo también da [].
    @discardableResult
    public func text(for page: Int, completion: @escaping @MainActor ([OCRLine]) -> Void) -> Cancellable {
        textResult(for: page) { completion($0 ?? []) }
    }

    /// Como `text(for:)`, pero distingue el fallo (nil: el ayudante falló o venció) de «sin texto» ([]); el fallo es reintentable.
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

    /// Variante bloqueante para trabajo en segundo plano (refprobe, pruebas): no llamar desde el hilo principal.
    public func textBlocking(page: Int) -> [OCRLine] {
        queue.sync { cachedLines(for: page) ?? (isScannedOnQueue(page) ? (recognize(page, token: nil) ?? []) : []) }
    }

    /// Fuerza el reconocimiento aunque la página tenga texto (solo diagnóstico).
    public func recognizeForced(page: Int) -> [OCRLine] { queue.sync { recognize(page, token: nil) ?? [] } }

    // MARK: Búsqueda página a página

    /// Recorre las páginas escaneadas desde `start` hacia delante (con vuelta) buscando `query`: cada página es un trabajo
    /// aparte en la cola serie, así que una petición del usuario (seleccionar, citar) se cuela entre dos páginas.
    /// Cancelable (la página en curso termina en el ayudante y queda en la caché). Las páginas con texto se saltan.
    /// `progress(página, vistas, total)` se avisa antes de reconocer una no guardada y cada 16 páginas leídas de la caché.
    /// Una página que falla se salta (no se reintenta en este recorrido).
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

/// Proceso `readerocr` (protocolo en `Sources/readerocr/main.swift`). Solo se usa desde la cola de `PageOCR`;
/// `terminate()` puede llamarse desde cualquier hilo (vigilante, reposo, cierre). Nunca se llama al cancelar una petición.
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

    /// Lee la siguiente línea reconocible; nil en EOF (el proceso terminó).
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

/// Render + Vision de una página: lo comparten la app (sin ayudante) y `readerocr`.
public enum OCREngine {
    static let maxSide: CGFloat = 2600, targetScale: CGFloat = 2
    private static let warmUpLock = NSLock()
    private static var didWarmUp = false

    /// Reconocimiento de prueba (una palabra dibujada) para que Vision prepare su modelo antes de la primera página real.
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
                let b = o.boundingBox       // normalizado, origen abajo-izquierda, en el espacio ya girado
                let d = CGRect(x: b.minX * ds.width, y: b.minY * ds.height, width: b.width * ds.width, height: b.height * ds.height)
                lines.append(OCRLine(text: t, rect: PageGeometry.toPage(d, cb: cb, rotation: rot), confidence: c.confidence))
            }
        }
        return failed || token?.isCancelled == true ? nil : lines
    }
}
