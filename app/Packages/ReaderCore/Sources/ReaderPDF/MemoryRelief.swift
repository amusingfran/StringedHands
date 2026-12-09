import Foundation
import Darwin

/// Tras una ráfaga de trabajo (miniaturas, recorte de márgenes) el montón se queda con páginas ya liberadas pero
/// todavía contadas como memoria del proceso. Esto se las devuelve al sistema; cuesta microsegundos.
public enum MemoryRelief {
    public static func trim() { malloc_zone_pressure_relief(nil, 0) }
}
