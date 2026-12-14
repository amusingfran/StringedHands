import Foundation
import Darwin

/// After a burst of work (thumbnails, margin crop) the heap keeps pages that were freed but
/// still count as process memory. This returns them to the system; it costs microseconds.
public enum MemoryRelief {
    public static func trim() { malloc_zone_pressure_relief(nil, 0) }
}
