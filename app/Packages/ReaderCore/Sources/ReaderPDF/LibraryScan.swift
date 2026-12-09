import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Un PDF encontrado en una carpeta: solo metadatos del sistema de archivos, sin leer su contenido.
public struct ScannedFile: Sendable, Hashable {
    public let url: URL
    public let size: Int64
    public let mtime: Double
    public let created: Date
    public init(url: URL, size: Int64, mtime: Double, created: Date) {
        self.url = url; self.size = size; self.mtime = mtime; self.created = created
    }
}

/// Recorrido recursivo de una carpeta: solo nombres y claves prefetcheadas (sin abrir archivos).
public enum FolderScanner {
    public static func scan(_ root: URL, limit: Int = 5000, isCancelled: () -> Bool = { false }) -> [ScannedFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .creationDateKey, .isRegularFileKey, .isPackageKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [ScannedFile] = []
        var n = 0
        for case let url as URL in en {
            n += 1
            if n & 63 == 0, isCancelled() { break }
            guard url.pathExtension.lowercased() == "pdf",
                  let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true, v.isPackage != true else { continue }
            out.append(ScannedFile(url: url, size: Int64(v.fileSize ?? 0),
                                   mtime: v.contentModificationDate?.timeIntervalSince1970 ?? 0,
                                   created: v.creationDate ?? v.contentModificationDate ?? Date(timeIntervalSince1970: 0)))
            if out.count >= limit { break }
        }
        return out
    }
}

/// Páginas, título y autor con CGPDFDocument (sin PDFDocument/PDFPage: mucho más ligero).
public enum PDFInfoReader {
    public struct Info { public var pageCount: Int; public var title: String?; public var author: String?; public var scanned: Bool? }

    public static func read(_ url: URL) -> (pageCount: Int, title: String?, author: String?)? {
        readFull(url).map { ($0.pageCount, $0.title, $0.author) }
    }

    /// Como `read`, más si parece escaneado (páginas de muestra sin fuentes y con imágenes: sin capa de texto). Sin contar
    /// ni decodificar flujos de contenido: solo los diccionarios de recursos de dos páginas.
    public static func readFull(_ url: URL) -> Info? {
        guard let doc = CGPDFDocument(url as CFURL) else { return nil }
        if doc.isEncrypted && !doc.isUnlocked && !doc.unlockWithPassword("") { return nil }
        var title: String?, author: String?
        if let info = doc.info {
            func str(_ key: String) -> String? {
                var s: CGPDFStringRef?
                guard CGPDFDictionaryGetString(info, key, &s), let s, let c = CGPDFStringCopyTextString(s) else { return nil }
                let t = (c as String).trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            title = str("Title"); author = str("Author")
        }
        return Info(pageCount: doc.numberOfPages, title: title, author: author, scanned: looksScanned(doc))
    }

    /// true si todas las páginas de muestra con contenido son solo imagen; false si alguna tiene texto; nil si no hay datos.
    static func looksScanned(_ doc: CGPDFDocument) -> Bool? {
        let n = doc.numberOfPages
        guard n > 0 else { return nil }
        var text = 0, image = 0
        for p in Set([max(1, n / 2), max(1, n / 3), min(n, 2)]) {
            guard let page = doc.page(at: p), let res = resources(of: page) else { continue }
            var fonts: CGPDFDictionaryRef?, xobj: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(res, "Font", &fonts), let fonts, CGPDFDictionaryGetCount(fonts) > 0 { text += 1 }
            else if CGPDFDictionaryGetDictionary(res, "XObject", &xobj), let xobj, CGPDFDictionaryGetCount(xobj) > 0 { image += 1 }
        }
        return text > 0 ? false : (image > 0 ? true : nil)
    }

    /// Recursos de la página (heredados del árbol de páginas si hace falta).
    private static func resources(of page: CGPDFPage) -> CGPDFDictionaryRef? {
        var d = page.dictionary
        for _ in 0..<12 {
            guard let cur = d else { return nil }
            var r: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(cur, "Resources", &r), let r { return r }
            var parent: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(cur, "Parent", &parent), let parent else { return nil }
            d = parent
        }
        return nil
    }
}

/// Lectura de metadatos en un proceso aparte (`readerocr --info`): abrir un PDF con CGPDFDocument deja en el montón mucha
/// memoria libre pero repartida entre los datos que sí se conservan, y la app no la recupera. El ayudante la libera al terminar.
extension PDFInfoReader {
    struct Wire: Codable, Equatable { var p: String; var n: Int?; var t: String?; var a: String?; var s: Bool? }

    /// Bucle del ayudante: una ruta por línea de entrada, una línea JSON por respuesta (`n` ausente = no se pudo leer).
    public static func serve(readLine: () -> String?, write: (String) -> Void) {
        while let path = readLine() {
            var w = Wire(p: path)
            autoreleasepool {
                if let i = readFull(URL(fileURLWithPath: path)) { w.n = i.pageCount; w.t = i.title; w.a = i.author; w.s = i.scanned }
            }
            if let d = try? JSONEncoder().encode(w) { write(String(decoding: d, as: UTF8.self)) }
        }
    }

    /// Lee varios PDF con un ayudante que termina al acabar. Devuelve lo que contestó (ruta → información, nil si no se pudo leer);
    /// lo que falte (sin ayudante, caído) lo lee quien llama en el propio proceso.
    public static func readBatch(_ urls: [URL], helper: URL? = nil) -> [String: Info?] {
        guard let helper = helper ?? PageOCR.helperExecutable, !urls.isEmpty else { return [:] }
        let proc = Process(), input = Pipe(), output = Pipe()
        proc.executableURL = helper; proc.arguments = ["--info"]
        proc.standardInput = input; proc.standardOutput = output; proc.standardError = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return [:] }
        // Las rutas caben de sobra en la tubería; se cierra la entrada y se lee hasta el final.
        try? input.fileHandleForWriting.write(contentsOf: Data(urls.map { $0.path.replacingOccurrences(of: "\n", with: " ") + "\n" }.joined().utf8))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        var out: [String: Info?] = [:]
        for line in data.split(separator: 10) {
            guard let w = try? JSONDecoder().decode(Wire.self, from: Data(line)) else { continue }
            let info: Info? = w.n.map { Info(pageCount: $0, title: w.t, author: w.a, scanned: w.s) }
            out.updateValue(info, forKey: w.p)   // `out[k] = nil` borraría la clave
        }
        return out
    }
}

/// Archivos que Calibre deja junto a cada libro (solo existencia).
public enum CalibreSidecar {
    public static func cover(for pdf: URL) -> URL? { sibling("cover.jpg", of: pdf) }
    public static func opf(for pdf: URL) -> URL? { sibling("metadata.opf", of: pdf) }
    private static func sibling(_ name: String, of pdf: URL) -> URL? {
        let u = pdf.deletingLastPathComponent().appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
}

public final class CoverRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    fileprivate weak var operation: Operation?
    public func cancel() { lock.lock(); flag = true; lock.unlock(); operation?.cancel() }
    fileprivate var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

/// Portadas: memoria (NSCache, límite en bytes) → JPEG en disco → cover.jpg de Calibre reducido al tamaño de la celda.
public final class CoverRenderer: @unchecked Sendable {
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Reader/covers", isDirectory: true)
    }
    private let directory: URL
    private let cache = NSCache<NSString, CGImage>()
    private let queue: OperationQueue = {
        let q = OperationQueue(); q.name = "reader.covers"; q.maxConcurrentOperationCount = 2; q.qualityOfService = .utility; return q
    }()

    public init(directory: URL = CoverRenderer.defaultDirectory, memoryLimit: Int = 24 << 20) {
        self.directory = directory
        cache.totalCostLimit = memoryLimit
        DispatchQueue.global(qos: .utility).async { Self.enforceDiskCap(directory) }
    }

    @discardableResult
    public func cover(for pdf: URL, documentID: String, pixelWidth: Int, completion: @escaping @MainActor (CGImage?) -> Void) -> CoverRequest {
        let req = CoverRequest()
        let key = "\(documentID)-\(pixelWidth)"
        func deliver(_ img: CGImage?) {
            DispatchQueue.main.async { if !req.isCancelled { MainActor.assumeIsolated { completion(img) } } }
        }
        if let hit = cache.object(forKey: key as NSString) { deliver(hit); return req }
        let op = BlockOperation()
        op.addExecutionBlock { [weak self, weak op] in
            guard let self, let op, !op.isCancelled, !req.isCancelled else { return }
            let file = self.directory.appendingPathComponent("\(key).jpg")
            var img: CGImage? = Self.load(file)
            if img == nil {
                // Solo la portada de Calibre; sin ella la interfaz dibuja una tarjeta tipográfica (no se renderiza la página 1).
                if let c = CalibreSidecar.cover(for: pdf) { img = Self.downscale(c, width: pixelWidth) }
                if let i = img, !op.isCancelled { self.write(i, to: file) }
            }
            if let i = img { self.cache.setObject(i, forKey: key as NSString, cost: i.bytesPerRow * i.height) }
            deliver(img)
        }
        req.operation = op
        queue.addOperation(op)
        return req
    }

    /// Vacía la memoria (el disco se queda). Llamar al cerrar la biblioteca, seguido de MemoryRelief.trim().
    public func purge() { queue.cancelAllOperations(); cache.removeAllObjects() }

    // MARK: - Implementación

    private static func load(_ file: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, nil)
    }

    private static func downscale(_ file: URL, width: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(file as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, w > 0,
              let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue else { return nil }
        let maxSide = Int((Double(width) * max(1, h / w)).rounded(.up))
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxSide]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, opts as CFDictionary)
    }

    static func renderFirstPage(_ url: URL, width: Int) -> CGImage? {
        guard width > 0, let doc = CGPDFDocument(url as CFURL) else { return nil }
        if doc.isEncrypted && !doc.isUnlocked && !doc.unlockWithPassword("") { return nil }
        guard let page = doc.page(at: 1) else { return nil }
        var box = page.getBoxRect(.cropBox)
        if box.isEmpty { box = page.getBoxRect(.mediaBox) }
        if page.rotationAngle % 180 != 0 { box = CGRect(x: 0, y: 0, width: box.height, height: box.width) }
        guard box.width > 0, box.height > 0 else { return nil }
        let height = max(1, Int((CGFloat(width) * box.height / box.width).rounded()))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(rect)
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        return ctx.makeImage()
    }

    private func write(_ img: CGImage, to file: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let d = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(d)
    }

    /// Si la carpeta pasa de 200 MB, borra lo más antiguo hasta bajar de 150 MB.
    static func enforceDiskCap(_ dir: URL, high: Int = 200 << 20, low: Int = 150 << 20) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentAccessDateKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var items: [(URL, Int, Date)] = files.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return nil }
            return (u, v.fileSize ?? 0, v.contentAccessDate ?? v.contentModificationDate ?? .distantPast)
        }
        var total = items.reduce(0) { $0 + $1.1 }
        guard total > high else { return }
        items.sort { $0.2 < $1.2 }
        for (u, s, _) in items where total > low { try? FileManager.default.removeItem(at: u); total -= s }
    }
}
