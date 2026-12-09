/// How the stage draws the rhythm (from Polymeter's MetronomeKit/Theme.swift; the rest of that file
/// is not needed here).
public enum StageStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case rings, lanes

    public var id: String { rawValue }
    public var title: String { self == .rings ? "Rings" : "Lanes" }
    public var symbol: String { self == .rings ? "circle.hexagongrid" : "line.3.horizontal" }
}
