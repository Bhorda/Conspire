//
//  DocumentStoreTests.swift
//  ConspireTests
//

import Foundation
import SwiftData
import Testing
@testable import Conspire

@MainActor
struct DocumentTextTests {

    /// The one transformation a document ever gets, and it has to happen on
    /// the way in: once an excerpt exists, every offset in the store depends
    /// on this text never changing again.
    @Test func windowsLineEndingsAreSettled() {
        #expect(DocumentText.normalised("one\r\ntwo\r\n") == "one\ntwo\n")
        #expect(DocumentText.normalised("old\rmac") == "old\nmac")
        #expect(DocumentText.normalised("already\nfine") == "already\nfine")
    }

    /// A CRLF left alone would cost an extra UTF-16 unit per line, so the same
    /// transcript exported from Windows and from anywhere else would not agree
    /// about where anything is.
    @Test func settlingLineEndingsKeepsTheOffsetsHonest() {
        let windows = DocumentText.normalised("Searle, Benjamin\r\n0:03\r\nFatigue")
        #expect(windows.utf16.count == "Searle, Benjamin\n0:03\nFatigue".utf16.count)
        let range = NSRange(location: 22, length: 7)
        #expect((windows as NSString).substring(with: range) == "Fatigue")
    }

    @Test func aByteOrderMarkIsDropped() {
        #expect(DocumentText.normalised("\u{FEFF}Fatigue") == "Fatigue")
        // Only at the front, and only one: a BOM mid-text is somebody's data.
        #expect(DocumentText.normalised("a\u{FEFF}b") == "a\u{FEFF}b")
    }

    /// The reader must not touch the characters it is given — an offset taken
    /// from the text view has to mean the same thing in the stored string.
    @Test func theReaderRendersTheTextItWasGiven() {
        let text = "Fatigue can go from the feeling\nlike you've hit a brick wall."
        let rendered = DocumentTextView.attributed(text, typography: ReaderTypography())
        #expect(rendered.string == text)
        #expect(rendered.length == text.utf16.count)
    }

    /// And setting it differently must not touch them either: the offsets an
    /// excerpt is anchored by have to survive the reader being made bigger.
    @Test func changingHowItIsSetDoesNotChangeWhatItSays() {
        let text = "Fatigue can go from the feeling\nlike you've hit a brick wall."
        let large = ReaderTypography(face: .mono, size: 22, lineSpacing: 2, letterSpacing: 1)

        let rendered = DocumentTextView.attributed(text, typography: large)

        #expect(rendered.string == text)
        #expect(rendered.length == text.utf16.count)
    }
}

@MainActor
struct DocumentStoreTests {

    private func makeDocuments(_ temp: TemporaryStore) -> DocumentStore {
        let documents = DocumentStore()
        // The same context the rest of the app uses, as the root view wires it.
        documents.configure(context: temp.service.context!)
        documents.setSpace(temp.service.activeSpaceID)
        return documents
    }

    private func writeFile(_ text: String, name: String = "P2 - JC.txt") throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "conspire-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func anImportedDocumentBelongsToTheOpenSpace() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)

        let id = try #require(documents.importDocument(name: "P2 - JC", text: "a brick wall"))
        let entity = try #require(documents.documentEntity(id: id))

        #expect(entity.spaceID == temp.service.activeSpaceID)
        #expect(entity.name == "P2 - JC")
        #expect(entity.text == "a brick wall")
        #expect(documents.documents.map(\.id) == [id])
        #expect(documents.documents.first?.characterCount == 12)
    }

    @Test func aFileIsReadAndNamedAfterItself() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let url = try writeFile("Participant  0:22\r\nNo.\r\n")

        let imported = documents.importDocuments(at: [url])

        #expect(imported.count == 1)
        let entity = try #require(documents.documentEntity(id: imported[0]))
        #expect(entity.name == "P2 - JC", "the extension should not be part of the name")
        #expect(entity.text == "Participant  0:22\nNo.\n", "line endings were not settled")
    }

    /// Accents are the ordinary case in interview data, not an edge one.
    @Test func textThatIsNotASCIISurvivesTheRoundTrip() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let words = "fatigue — “a brick wall”, naïve, 😮‍💨"
        let url = try writeFile(words)

        let imported = documents.importDocuments(at: [url])
        let importedID = try #require(imported.first)
        let entity = try #require(documents.documentEntity(id: importedID))

        #expect(entity.text == words)
    }

    @Test func aFileThatCannotBeReadIsNotImported() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let missing = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "conspire-missing-\(UUID().uuidString).txt")

        #expect(documents.importDocuments(at: [missing]).isEmpty)
        #expect(documents.documents.isEmpty)
    }

    @Test func documentsAreListedNewestFirst() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let context = temp.service.context!
        let spaceID = temp.service.activeSpaceID!

        for (index, name) in ["oldest", "middle", "newest"].enumerated() {
            context.insert(
                DocumentEntity(
                    spaceID: spaceID,
                    name: name,
                    text: name,
                    importedAt: Date(timeIntervalSince1970: Double(index) * 1_000)
                )
            )
        }
        try context.save()
        documents.refresh()

        #expect(documents.documents.map(\.name) == ["newest", "middle", "oldest"])
    }

    @Test func openingLoadsTheWordsAndClosingLetsThemGo() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let id = try #require(documents.importDocument(name: "P2 - JC", text: "a brick wall"))

        documents.open(id: id)
        #expect(documents.openDocumentID == id)
        #expect(documents.openDocumentName == "P2 - JC")
        #expect(documents.openDocumentText == "a brick wall")

        documents.closeDocument()
        #expect(documents.openDocumentID == nil)
        #expect(documents.openDocumentText.isEmpty, "the board is showing; drop the text")
    }

    @Test func renamingReachesTheOpenDocument() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let id = try #require(documents.importDocument(name: "P2 - JC", text: "a brick wall"))
        documents.open(id: id)

        documents.rename(id: id, name: "  P2 — Jane  ")

        #expect(documents.openDocumentName == "P2 — Jane")
        #expect(documents.documents.first?.name == "P2 — Jane")

        // An empty name is a slip, not an instruction.
        documents.rename(id: id, name: "   ")
        #expect(documents.openDocumentName == "P2 — Jane")
    }

    @Test func deletingADocumentTakesItsExcerpts() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let context = temp.service.context!
        let id = try #require(documents.importDocument(name: "P2 - JC", text: "a brick wall"))

        context.insert(
            ExcerptEntity(
                documentID: id,
                textResourceID: UUID(),
                start: 2,
                length: 10,
                quotedText: "brick wall"
            )
        )
        // One belonging to another document, which must be left alone.
        let other = try #require(documents.importDocument(name: "P1 - NZ", text: "hello"))
        context.insert(
            ExcerptEntity(
                documentID: other,
                textResourceID: UUID(),
                start: 0,
                length: 5,
                quotedText: "hello"
            )
        )
        try context.save()
        documents.open(id: id)

        documents.delete(id: id)

        #expect(documents.openDocumentID == nil, "the open document was deleted under us")
        #expect(documents.documents.map(\.id) == [other])
        let left = try context.fetch(FetchDescriptor<ExcerptEntity>())
        #expect(left.count == 1)
        #expect(left.first?.documentID == other)
    }

    @Test func switchingSpaceClosesTheDocumentAndChangesTheList() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let first = try #require(documents.importDocument(name: "P2 - JC", text: "a brick wall"))
        documents.open(id: first)

        temp.service.createSpace()
        documents.setSpace(temp.service.activeSpaceID)

        #expect(documents.openDocumentID == nil, "another study's transcript stayed on screen")
        #expect(documents.documents.isEmpty)

        let second = try #require(documents.importDocument(name: "P9 - Prolific", text: "hello"))
        #expect(documents.documents.map(\.id) == [second])
        #expect(first != second)
    }

    /// Documents are scoped by a plain `spaceID`, so nothing cascades — the
    /// same way fields and links needed purging when a board went.
    @Test func deletingASpaceTakesItsDocumentsAndExcerpts() throws {
        let temp = try TemporaryStore()
        let documents = makeDocuments(temp)
        let context = temp.service.context!
        let doomedSpace = try #require(temp.service.activeSpaceID)
        let id = try #require(documents.importDocument(name: "P2 - JC", text: "a brick wall"))
        context.insert(
            ExcerptEntity(
                documentID: id,
                textResourceID: UUID(),
                start: 2,
                length: 10,
                quotedText: "brick wall"
            )
        )
        try context.save()

        // A space can only go when there is another to fall back to.
        temp.service.createSpace()
        temp.service.deleteSpace(id: doomedSpace)

        #expect(try context.fetch(FetchDescriptor<DocumentEntity>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<ExcerptEntity>()).isEmpty)
    }
}
