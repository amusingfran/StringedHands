import Foundation
import Testing
@testable import StringHubUI

struct AddFilesTests {
    @Test func filesGoToTheFolderTheLibraryReads() {
        #expect(LibraryModel.destination(for: URL(fileURLWithPath: "/x/Song.GPX")) == "Tabs")
        #expect(LibraryModel.destination(for: URL(fileURLWithPath: "/x/Etude.ly")) == "Tabs")
        #expect(LibraryModel.destination(for: URL(fileURLWithPath: "/x/Book.pdf")) == "Methods")
        #expect(LibraryModel.destination(for: URL(fileURLWithPath: "/x/Book.epub")) == "Methods")
        #expect(LibraryModel.destination(for: URL(fileURLWithPath: "/x/Track 01.MP3")) == "Audio")
        #expect(LibraryModel.destination(for: URL(fileURLWithPath: "/x/notes.txt")) == nil)
    }
}
