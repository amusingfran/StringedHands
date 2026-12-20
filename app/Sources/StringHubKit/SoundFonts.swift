import CryptoKit
import Foundation
import Observation

/// Use the bundled banks when both are present, with a download fallback for older builds.
@MainActor
@Observable
public final class SoundFonts {
    public enum State: Equatable {
        case ready
        case missing
        /// 0…1 over both files, by size.
        case downloading(Double)
        case failed(String)
    }

    struct File {
        let name: String
        let url: URL
        let sha256: String
        let bytes: Int
    }

    /// GeneralUser GS 2.0.3 (S. Christian Collins, free licence) and TimGM6mb (Tim Brechbill, GPL-2),
    /// the same files `scripts/fetch-assets.sh` verifies.
    static let files = [
        File(name: "GeneralUser-GS.sf2",
             url: URL(string: "https://raw.githubusercontent.com/mrbumpy409/GeneralUser-GS/main/GeneralUser-GS.sf2")!,
             sha256: "9575028c7a1f589f5770fccc8cff2734566af40cd26ed836944e9a5152688cfe", bytes: 32_319_396),
        File(name: "TimGM6mb.sf2",
             url: URL(string: "https://raw.githubusercontent.com/craffel/pretty-midi/main/pretty_midi/TimGM6mb.sf2")!,
             sha256: "82475b91a76de15cb28a104707d3247ba932e228bada3f47bba63c6b31aaf7a1", bytes: 5_994_284),
    ]

    public static var totalMegabytes: Int { files.reduce(0) { $0 + $1.bytes } / 1_000_000 }

    public let directory: URL
    public private(set) var state: State = .missing
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(directory: URL) {
        self.directory = directory
        state = Self.files.allSatisfy { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0.name).path) } ? .ready : .missing
    }

    /// Only use a read-only bundle when no downloads are required.
    public static func defaultDirectory() -> URL {
        if let dir = Bundle.main.resourceURL?.appendingPathComponent("SoundFonts", isDirectory: true),
           files.allSatisfy({ FileManager.default.isReadableFile(atPath: dir.appendingPathComponent($0.name).path) }) {
            return dir
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StringHub/SoundFonts", isDirectory: true)
    }

    /// Download whatever is missing; `loaded` runs on the main actor after each file arrives.
    public func download(loaded: @escaping @MainActor () -> Void) {
        guard state != .ready, task == nil else { return }
        let dir = directory
        task = Task { [weak self] in
            defer { self?.task = nil }
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let total = Double(Self.files.reduce(0) { $0 + $1.bytes })
                var done = 0.0
                for f in Self.files {
                    let dest = dir.appendingPathComponent(f.name)
                    if !FileManager.default.fileExists(atPath: dest.path) {
                        self?.state = .downloading(done / total)
                        try await Self.fetch(f, to: dest)
                        loaded()
                    }
                    done += Double(f.bytes)
                    self?.state = .downloading(done / total)
                }
                self?.state = .ready
            } catch {
                self?.state = .failed(error.localizedDescription)
            }
        }
    }

    nonisolated static func fetch(_ f: File, to dest: URL) async throws {
        let (tmp, response) = try await URLSession.shared.download(from: f.url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SoundFontError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let digest = SHA256.hash(data: try Data(contentsOf: tmp, options: .mappedIfSafe))
            .map { String(format: "%02x", $0) }.joined()
        guard digest == f.sha256 else {
            try? FileManager.default.removeItem(at: tmp)
            throw SoundFontError.checksum(f.name)
        }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }
}

enum SoundFontError: LocalizedError {
    case http(Int)
    case checksum(String)

    var errorDescription: String? {
        switch self {
        case .http(let c): "the server answered \(c)"
        case .checksum(let n): "\(n) did not match its checksum"
        }
    }
}
