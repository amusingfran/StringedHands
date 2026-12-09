import Foundation
import Testing
import StringHubKit

struct TrackCueTests {
    @Test func cueFileRoundTrips() {
        let cues = [TrackCue(bar: 1, track: 4), TrackCue(bar: 33, track: 7)]
        let text = TrackCueFile.text(cues, names: ["Drums", "Vox", "Sax", "Clean", "Rhythm", "x", "y", "Solo"])
        #expect(text.contains("- bar 33 · track 8 · Solo"))
        #expect(TrackCueFile.parse(text) == cues)
        #expect(TrackCueFile.url(forTab: URL(fileURLWithPath: "/g/Tabs/Drive Home.gp")).lastPathComponent == "Drive Home.cues.md")
    }

    @Test func handWrittenLinesAreForgiving() {
        let cues = TrackCueFile.parse("# Cues\n\n- Bar 9 · Track 2\n- bar 3 · track 1 · Rhythm\nnotes\n- bar 9 · track 3\n- bar x · track 1\n")
        #expect(cues == [TrackCue(bar: 3, track: 0), TrackCue(bar: 9, track: 2)])
    }

    @Test func theLastCueAtOrBeforeTheBarIsInForce() {
        let cues = [TrackCue(bar: 5, track: 1), TrackCue(bar: 33, track: 2)]
        #expect(TrackCueFile.active(cues, at: 4) == nil)
        #expect(TrackCueFile.active(cues, at: 5)?.track == 1)
        #expect(TrackCueFile.active(cues, at: 40)?.track == 2)
    }
}

@MainActor
struct StoreClampTests {
    // ⌘+ crashed: the zoom clamped itself in didSet, which recursed forever under @Observable.
    @Test func zoomAndClickVolumeClampWithoutRecursing() {
        let hub = HubStore(audioEnabled: false)
        let saved = (UserDefaults.standard.object(forKey: "scoreZoom"), UserDefaults.standard.object(forKey: "clickVolume"))
        defer {
            UserDefaults.standard.set(saved.0, forKey: "scoreZoom")
            UserDefaults.standard.set(saved.1, forKey: "clickVolume")
        }
        hub.zoom = 1
        hub.zoom += 0.1
        #expect(hub.zoom == 1.1)
        hub.zoom = 9
        #expect(hub.zoom == 3)
        hub.zoom = 0.1
        #expect(hub.zoom == 0.5)
        hub.clickVolume = 4
        #expect(hub.clickVolume == 1)
        hub.clickVolume = -1
        #expect(hub.clickVolume == 0)
    }
}
