//
//  SchemaMigrationTests.swift
//  ConspireTests
//

import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import Conspire

/// Renaming `ProjectEntity` to `SpaceEntity` is a schema change that SwiftData
/// cannot work out for itself, and the only copy of anybody's boards is the one
/// on their own disk. So these are not tests of a function — they are the
/// evidence that a store written by the shipped app comes across whole.
///
/// Every one of them writes a real file with the **old** schema and no
/// migration plan, exactly as the previous build would have, closes it, and
/// then opens it the way the app now does.
@MainActor
struct SchemaMigrationTests {

    /// A store as version 1 left it. The container is scoped to this function
    /// so it is closed before anything reopens the file.
    private func writeVersionOneStore(
        spaces: [(id: UUID, name: String, lastOpened: Date)],
        boardsPerSpace: Int = 2,
        withResources: Bool = true
    ) throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "conspire-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "Test.store")

        // No migration plan, and the version 1 schema: this is the old app.
        let container = try ModelContainer(
            for: Schema(versionedSchema: SpaceSchemaV1.self),
            configurations: ModelConfiguration(url: url)
        )
        let context = ModelContext(container)

        for space in spaces {
            let project = SpaceSchemaV1.ProjectEntity(id: space.id, name: space.name)
            project.lastOpenedAt = space.lastOpened
            context.insert(project)

            for index in 0..<boardsPerSpace {
                let board = SpaceSchemaV1.BoardEntity(
                    name: "\(space.name) board \(index)",
                    projectID: space.id
                )
                context.insert(board)
                let note = SpaceSchemaV1.NoteEntity(text: "note \(index)", colour: 1)
                note.board = board
                context.insert(note)
            }

            if withResources {
                context.insert(
                    SpaceSchemaV1.ImageResourceEntity(
                        projectID: space.id,
                        name: "\(space.name) picture",
                        originalData: Data([1, 2, 3]),
                        displayData: Data([4, 5, 6]),
                        thumbnailData: Data([7, 8, 9]),
                        nativeWidth: 800,
                        nativeHeight: 400,
                        displayPixelCap: 800
                    )
                )
                context.insert(
                    SpaceSchemaV1.TextResourceEntity(
                        projectID: space.id, text: "\(space.name) quote"
                    )
                )
            }
        }
        try context.save()
        return url
    }

    // MARK: - The one that matters

    @Test func aProjectComesAcrossAsASpaceWithTheSameIdentity() throws {
        let id = UUID()
        let opened = Date(timeIntervalSince1970: 1_700_000_000)
        let url = try writeVersionOneStore(
            spaces: [(id: id, name: "Fieldwork", lastOpened: opened)]
        )

        let migrated = ModelContext(try ConspireStore.container(at: url))
        let spaces = try migrated.fetch(FetchDescriptor<SpaceEntity>())

        #expect(spaces.count == 1)
        #expect(spaces.first?.id == id, "a new id would orphan every board in it")
        #expect(spaces.first?.name == "Fieldwork")
        // Its own history, not the moment it was migrated.
        #expect(spaces.first?.lastOpenedAt == opened)
    }

    @Test func theBoardsStillBelongToIt() throws {
        let id = UUID()
        let url = try writeVersionOneStore(
            spaces: [(id: id, name: "Fieldwork", lastOpened: .now)], boardsPerSpace: 3
        )

        let migrated = ModelContext(try ConspireStore.container(at: url))
        let boards = try migrated.fetch(FetchDescriptor<BoardEntity>())

        #expect(boards.count == 3)
        #expect(
            boards.allSatisfy { $0.spaceID == id },
            "the renamed column did not carry its values: \(boards.map(\.spaceID))"
        )
    }

    /// The resources are the ones with a *non-optional* space id, so a failed
    /// column rename would show up here as a store that will not open at all,
    /// or as rows pointing at nothing.
    @Test func theLibraryStillBelongsToIt() throws {
        let id = UUID()
        let url = try writeVersionOneStore(
            spaces: [(id: id, name: "Fieldwork", lastOpened: .now)]
        )

        let migrated = ModelContext(try ConspireStore.container(at: url))
        let images = try migrated.fetch(FetchDescriptor<ImageResourceEntity>())
        let texts = try migrated.fetch(FetchDescriptor<TextResourceEntity>())

        #expect(images.count == 1)
        #expect(images.first?.spaceID == id)
        #expect(images.first?.name == "Fieldwork picture")
        // And the blobs are still there, which is what external storage is for.
        #expect(images.first?.originalData == Data([1, 2, 3]))
        #expect(images.first?.displayData == Data([4, 5, 6]))
        #expect(images.first?.thumbnailData == Data([7, 8, 9]))

        #expect(texts.count == 1)
        #expect(texts.first?.spaceID == id)
        #expect(texts.first?.text == "Fieldwork quote")
    }

    @Test func theNotesStillBelongToTheirBoards() throws {
        let url = try writeVersionOneStore(
            spaces: [(id: UUID(), name: "Fieldwork", lastOpened: .now)], boardsPerSpace: 2
        )

        let migrated = ModelContext(try ConspireStore.container(at: url))
        let boards = try migrated.fetch(FetchDescriptor<BoardEntity>())
        let notes = try migrated.fetch(FetchDescriptor<NoteEntity>())

        #expect(notes.count == 2)
        #expect(notes.allSatisfy { $0.board != nil }, "the relationship was lost")
        #expect(boards.allSatisfy { $0.notes.count == 1 })
    }

    /// More than one space, which is where carrying the ids matters most: get
    /// it wrong and every board lands in the same place.
    @Test func severalProjectsStayApart() throws {
        let first = UUID()
        let second = UUID()
        let url = try writeVersionOneStore(
            spaces: [
                (id: first, name: "Alpha", lastOpened: Date(timeIntervalSince1970: 1_000)),
                (id: second, name: "Beta", lastOpened: Date(timeIntervalSince1970: 2_000)),
            ],
            boardsPerSpace: 2
        )

        let migrated = ModelContext(try ConspireStore.container(at: url))
        let spaces = try migrated.fetch(FetchDescriptor<SpaceEntity>())
        let boards = try migrated.fetch(FetchDescriptor<BoardEntity>())

        #expect(Set(spaces.map(\.id)) == [first, second])
        #expect(boards.filter { $0.spaceID == first }.count == 2)
        #expect(boards.filter { $0.spaceID == second }.count == 2)
        #expect(
            boards.filter { $0.spaceID == first }.allSatisfy { $0.name.hasPrefix("Alpha") },
            "the boards were shuffled between spaces"
        )
    }

    // MARK: - And the app on top of it

    /// The migration is only half the job: the app has to open that store and
    /// find its way around without re-homing anything or making a duplicate.
    @Test func theAppOpensTheMigratedStoreAndLeavesItAlone() throws {
        let id = UUID()
        let url = try writeVersionOneStore(
            spaces: [(id: id, name: "Fieldwork", lastOpened: .now)], boardsPerSpace: 2
        )

        let service = WhiteboardPersistenceService()
        service.configure(context: ModelContext(try ConspireStore.container(at: url)))
        service.bootstrap()

        #expect(service.spaces.count == 1, "bootstrap made a second space")
        #expect(service.activeSpaceID == id)
        #expect(service.activeSpaceName == "Fieldwork")
        #expect(service.spaces.first?.boardCount == 2)
        #expect(service.activeBoardID != nil)
    }

    /// `adoptSpacelessBoards` keys on a nil space id, so a board that already
    /// had one must come across with it — otherwise the migration would hand
    /// every board to whichever space happened to be most recent.
    @Test func nothingIsAdoptedThatAlreadyHadAHome() throws {
        let first = UUID()
        let second = UUID()
        let url = try writeVersionOneStore(
            spaces: [
                (id: first, name: "Alpha", lastOpened: Date(timeIntervalSince1970: 1_000)),
                (id: second, name: "Beta", lastOpened: Date(timeIntervalSince1970: 2_000)),
            ],
            boardsPerSpace: 2
        )

        let context = ModelContext(try ConspireStore.container(at: url))
        let service = WhiteboardPersistenceService()
        service.configure(context: context)
        service.bootstrap()

        let boards = try context.fetch(FetchDescriptor<BoardEntity>())
        #expect(boards.filter { $0.spaceID == first }.count == 2)
        #expect(boards.filter { $0.spaceID == second }.count == 2)
    }

    /// An empty store on the old schema, which is a real case: somebody who
    /// launched the app once and never made anything.
    @Test func anEmptyVersionOneStoreMigratesAndBootstraps() throws {
        let url = try writeVersionOneStore(spaces: [], withResources: false)

        let service = WhiteboardPersistenceService()
        service.configure(context: ModelContext(try ConspireStore.container(at: url)))
        service.bootstrap()

        #expect(service.spaces.count == 1, "a store with nothing in it should get one space")
        #expect(service.activeBoardID != nil)
    }

    /// Writing and reopening on the current schema must not run the stage
    /// again — the plan should see a store already at version 2 and do nothing.
    @Test func migratingIsNotRepeatedOnTheNextLaunch() throws {
        let id = UUID()
        let url = try writeVersionOneStore(
            spaces: [(id: id, name: "Fieldwork", lastOpened: .now)]
        )

        _ = try ConspireStore.container(at: url)
        let second = ModelContext(try ConspireStore.container(at: url))
        let spaces = try second.fetch(FetchDescriptor<SpaceEntity>())

        #expect(spaces.count == 1, "the stage ran twice and duplicated the space")
        #expect(spaces.first?.id == id)
    }

    // MARK: - Version 2 to version 3

    /// A store as version 2 left it: spaces already, but no documents, no
    /// excerpts, and notes and text resources one column short of version 3.
    private func writeVersionTwoStore(
        spaceID: UUID,
        spaceName: String = "Fieldwork",
        boards: Int = 2,
        withResources: Bool = true
    ) throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "conspire-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "Test.store")

        let container = try ModelContainer(
            for: Schema(versionedSchema: SpaceSchemaV2.self),
            configurations: ModelConfiguration(url: url)
        )
        let context = ModelContext(container)

        context.insert(SpaceEntity(id: spaceID, name: spaceName))

        for index in 0..<boards {
            let board = SpaceSchemaV2.BoardEntity(
                name: "\(spaceName) board \(index)", spaceID: spaceID
            )
            context.insert(board)

            let note = SpaceSchemaV2.NoteEntity(text: "note \(index)", colour: 1)
            note.board = board
            context.insert(note)

            let group = SpaceSchemaV2.NoteGroupEntity(
                anchorX: Double(index) * 10,
                anchorY: 5,
                zOrder: index,
                noteIDsBlob: NoteGroupEntity.encodeNoteIDs([note.id])
            )
            group.board = board
            context.insert(group)
        }

        if withResources {
            context.insert(
                SpaceSchemaV2.TextResourceEntity(spaceID: spaceID, text: "accepting fatigue")
            )
            context.insert(
                ImageResourceEntity(
                    spaceID: spaceID,
                    name: "\(spaceName) picture",
                    originalData: Data([1, 2, 3]),
                    displayData: Data([4, 5, 6]),
                    thumbnailData: Data([7, 8, 9]),
                    nativeWidth: 800,
                    nativeHeight: 400,
                    displayPixelCap: 800
                )
            )
        }
        try context.save()
        return url
    }

    /// The boards and their contents are what a person would lose, and a
    /// lightweight stage is only lightweight if it actually leaves them alone.
    @Test func aVersionTwoStoreKeepsItsBoardsNotesAndGroups() throws {
        let id = UUID()
        let url = try writeVersionTwoStore(spaceID: id, boards: 3)

        let migrated = ModelContext(try ConspireStore.container(at: url))
        let boards = try migrated.fetch(FetchDescriptor<BoardEntity>())
        let notes = try migrated.fetch(FetchDescriptor<NoteEntity>())
        let groups = try migrated.fetch(FetchDescriptor<NoteGroupEntity>())

        #expect(boards.count == 3)
        #expect(boards.allSatisfy { $0.spaceID == id })
        #expect(notes.count == 3)
        #expect(notes.allSatisfy { $0.board != nil }, "the relationship was lost")
        #expect(groups.count == 3)
        #expect(groups.allSatisfy { $0.board != nil })
        // The group still points at the note it was made from.
        for group in groups {
            let ids = NoteGroupEntity.decodeNoteIDs(group.noteIDsBlob)
            #expect(ids.count == 1)
            #expect(notes.contains { $0.id == ids[0] }, "a group lost its note")
        }
    }

    /// The new columns arrive empty rather than absent, which is the whole of
    /// what "nullable" has to mean for rows written before they existed.
    @Test func theNewColumnsArriveEmptyOnOldRows() throws {
        let id = UUID()
        let url = try writeVersionTwoStore(spaceID: id, boards: 1)

        let migrated = ModelContext(try ConspireStore.container(at: url))
        let notes = try migrated.fetch(FetchDescriptor<NoteEntity>())
        let texts = try migrated.fetch(FetchDescriptor<TextResourceEntity>())
        let images = try migrated.fetch(FetchDescriptor<ImageResourceEntity>())

        #expect(notes.count == 1)
        #expect(notes.first?.excerptID == nil)
        #expect(notes.first?.text == "note 0")

        #expect(texts.count == 1)
        #expect(texts.first?.definition == nil)
        #expect(texts.first?.text == "accepting fatigue", "a text resource lost its words")
        #expect(texts.first?.spaceID == id)

        // Untouched by this version, and the blobs are the expensive thing to
        // get wrong.
        #expect(images.first?.originalData == Data([1, 2, 3]))
        #expect(images.first?.displayData == Data([4, 5, 6]))
        #expect(images.first?.thumbnailData == Data([7, 8, 9]))
    }

    /// The point of the version: a migrated store can hold a document and the
    /// excerpts taken from it.
    @Test func aMigratedStoreCanHoldDocumentsAndExcerpts() throws {
        let spaceID = UUID()
        let url = try writeVersionTwoStore(spaceID: spaceID, boards: 1)

        let context = ModelContext(try ConspireStore.container(at: url))
        let code = try #require(try context.fetch(FetchDescriptor<TextResourceEntity>()).first)

        let document = DocumentEntity(
            spaceID: spaceID,
            name: "P2 - JC",
            text: "Fatigue can go from the feeling like you've hit a brick wall."
        )
        context.insert(document)
        context.insert(
            ExcerptEntity(
                documentID: document.id,
                textResourceID: code.id,
                start: 0,
                length: 7,
                quotedText: "Fatigue"
            )
        )
        try context.save()

        let reread = ModelContext(try ConspireStore.container(at: url))
        let documents = try reread.fetch(FetchDescriptor<DocumentEntity>())
        let excerpts = try reread.fetch(FetchDescriptor<ExcerptEntity>())

        #expect(documents.count == 1)
        #expect(documents.first?.spaceID == spaceID)
        #expect(documents.first?.name == "P2 - JC")
        #expect(excerpts.count == 1)
        #expect(excerpts.first?.documentID == documents.first?.id)
        #expect(excerpts.first?.textResourceID == code.id)
        #expect(excerpts.first?.range == NSRange(location: 0, length: 7))
        #expect(excerpts.first?.quotedText == "Fatigue")
    }

    /// One to many, and the store has to say so: the same words marked with
    /// two different resources are two rows over identical offsets, and
    /// neither is a duplicate of the other.
    @Test func oneSpanTakesSeveralExcerpts() throws {
        let spaceID = UUID()
        let url = try writeVersionTwoStore(spaceID: spaceID, boards: 1, withResources: false)

        let context = ModelContext(try ConspireStore.container(at: url))
        let document = DocumentEntity(spaceID: spaceID, name: "P2 - JC", text: "a brick wall")
        context.insert(document)

        let first = TextResourceEntity(spaceID: spaceID, text: "metaphor")
        let second = TextResourceEntity(spaceID: spaceID, text: "insurmountable")
        context.insert(first)
        context.insert(second)

        for resource in [first, second] {
            context.insert(
                ExcerptEntity(
                    documentID: document.id,
                    textResourceID: resource.id,
                    start: 2,
                    length: 10,
                    quotedText: "brick wall"
                )
            )
        }
        try context.save()

        let reread = ModelContext(try ConspireStore.container(at: url))
        let excerpts = try reread.fetch(FetchDescriptor<ExcerptEntity>())

        #expect(excerpts.count == 2)
        #expect(Set(excerpts.map(\.start)) == [2], "the two rows should cover the same span")
        #expect(Set(excerpts.map(\.textResourceID)) == [first.id, second.id])
    }

    /// A note can be a quote lifted from a document, which is the column the
    /// board needs to show one without letting anybody edit it.
    @Test func aNoteCanCarryAnExcerptID() throws {
        let spaceID = UUID()
        let url = try writeVersionTwoStore(spaceID: spaceID, boards: 1, withResources: false)

        let context = ModelContext(try ConspireStore.container(at: url))
        let board = try #require(try context.fetch(FetchDescriptor<BoardEntity>()).first)
        let document = DocumentEntity(spaceID: spaceID, name: "P2 - JC", text: "a brick wall")
        context.insert(document)

        let excerpt = ExcerptEntity(
            documentID: document.id,
            textResourceID: UUID(),
            start: 2,
            length: 10,
            quotedText: "brick wall"
        )
        context.insert(excerpt)

        let note = NoteEntity(text: "brick wall", excerptID: excerpt.id)
        note.board = board
        context.insert(note)
        try context.save()

        let reread = ModelContext(try ConspireStore.container(at: url))
        let quoted = try reread.fetch(FetchDescriptor<NoteEntity>()).filter { $0.excerptID != nil }

        #expect(quoted.count == 1)
        #expect(quoted.first?.excerptID == excerpt.id)
        #expect(quoted.first?.board != nil, "a quote note still belongs to its board")
    }

    /// Somebody who has not opened the app since before spaces existed goes
    /// across two stages in one launch, and the custom one still has to run.
    // MARK: - Version 3 to version 4

    /// A store at version 3 with codes and excerpts already in it, which is
    /// what a real study looks like before this migration runs.
    private func writeVersionThreeStore(spaceID: UUID) throws -> (url: URL, codeID: UUID) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "conspire-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "Test.store")

        let container = try ModelContainer(
            for: Schema(versionedSchema: SpaceSchemaV3.self),
            configurations: ModelConfiguration(url: url)
        )
        let context = ModelContext(container)

        context.insert(SpaceEntity(id: spaceID, name: "Fieldwork"))
        // Only the text resource is frozen at version 3; a board is still the
        // live model there, because version 4 does not touch one.
        let board = BoardEntity(name: "Themes", spaceID: spaceID)
        context.insert(board)

        let code = SpaceSchemaV3.TextResourceEntity(
            spaceID: spaceID, text: "accepting fatigue", colour: 3
        )
        context.insert(code)

        let document = DocumentEntity(spaceID: spaceID, name: "P1 - NZ", text: "It is a brick wall.")
        context.insert(document)
        context.insert(
            ExcerptEntity(
                documentID: document.id,
                textResourceID: code.id,
                start: 8,
                length: 10,
                quotedText: "brick wall"
            )
        )
        try context.save()
        return (url, code.id)
    }

    @Test func aVersionThreeStoreKeepsItsCodesAndExcerpts() throws {
        let spaceID = UUID()
        let written = try writeVersionThreeStore(spaceID: spaceID)

        let context = ModelContext(try ConspireStore.container(at: written.url))
        let codes = try context.fetch(FetchDescriptor<TextResourceEntity>())
        let excerpts = try context.fetch(FetchDescriptor<ExcerptEntity>())

        #expect(codes.count == 1)
        #expect(codes.first?.text == "accepting fatigue")
        #expect(codes.first?.colour == 3, "the colour it was given survives")
        #expect(excerpts.count == 1)
        #expect(excerpts.first?.quotedText == "brick wall")
        #expect(excerpts.first?.textResourceID == written.codeID, "still on its code")
    }

    @Test func theParentArrivesEmptyOnEveryOldCode() throws {
        let written = try writeVersionThreeStore(spaceID: UUID())

        let context = ModelContext(try ConspireStore.container(at: written.url))
        let codes = try context.fetch(FetchDescriptor<TextResourceEntity>())

        #expect(codes.allSatisfy { $0.parentID == nil }, "nothing was nested before this")
    }

    /// And the column is usable afterwards, which is the whole point of adding
    /// it: a code can be put under another and still be there next launch.
    @Test func aMigratedStoreCanNestOneCodeUnderAnother() throws {
        let spaceID = UUID()
        let written = try writeVersionThreeStore(spaceID: spaceID)

        let first = ModelContext(try ConspireStore.container(at: written.url))
        let theme = TextResourceEntity(spaceID: spaceID, text: "living with it")
        first.insert(theme)
        let existing = try #require(
            try first.fetch(FetchDescriptor<TextResourceEntity>())
                .first { $0.id == written.codeID }
        )
        existing.parentID = theme.id
        try first.save()

        let second = ModelContext(try ConspireStore.container(at: written.url))
        let reread = try #require(
            try second.fetch(FetchDescriptor<TextResourceEntity>())
                .first { $0.id == written.codeID }
        )

        #expect(reread.parentID == theme.id)
    }

    @Test func aVersionFourStoreIsLeftAlone() throws {
        let written = try writeVersionThreeStore(spaceID: UUID())

        let first = ModelContext(try ConspireStore.container(at: written.url))
        try first.save()
        let second = ModelContext(try ConspireStore.container(at: written.url))

        #expect(try second.fetch(FetchDescriptor<TextResourceEntity>()).count == 1)
    }

    @Test func aVersionOneStoreChainsAllTheWayToVersionFour() throws {
        let id = UUID()
        let url = try writeVersionOneStore(
            spaces: [(id: id, name: "Fieldwork", lastOpened: .now)], boardsPerSpace: 1
        )

        let context = ModelContext(try ConspireStore.container(at: url))
        let resources = try context.fetch(FetchDescriptor<TextResourceEntity>())

        #expect(try context.fetch(FetchDescriptor<SpaceEntity>()).count == 1)
        #expect(!resources.isEmpty, "version 1's library came the whole way")
        #expect(resources.allSatisfy { $0.parentID == nil })
    }

    @Test func aVersionOneStoreChainsAllTheWayToVersionThree() throws {
        let id = UUID()
        let opened = Date(timeIntervalSince1970: 1_700_000_000)
        let url = try writeVersionOneStore(
            spaces: [(id: id, name: "Fieldwork", lastOpened: opened)], boardsPerSpace: 2
        )

        let context = ModelContext(try ConspireStore.container(at: url))
        let spaces = try context.fetch(FetchDescriptor<SpaceEntity>())
        let boards = try context.fetch(FetchDescriptor<BoardEntity>())

        #expect(spaces.count == 1)
        #expect(spaces.first?.id == id, "the custom stage was skipped on the way to 3")
        #expect(spaces.first?.lastOpenedAt == opened)
        #expect(boards.count == 2)
        #expect(boards.allSatisfy { $0.spaceID == id })

        // And version 3's own tables are there at the end of the chain.
        let document = DocumentEntity(spaceID: id, name: "P1 - NZ", text: "hello")
        context.insert(document)
        try context.save()
        #expect(try context.fetch(FetchDescriptor<DocumentEntity>()).count == 1)
    }

    /// The same guarantee the version 2 stage had: opening a store already at
    /// version 3 must not run anything.
    @Test func aVersionThreeStoreIsLeftAlone() throws {
        let spaceID = UUID()
        let url = try writeVersionTwoStore(spaceID: spaceID, boards: 1)

        let first = ModelContext(try ConspireStore.container(at: url))
        first.insert(DocumentEntity(spaceID: spaceID, name: "P1 - NZ", text: "hello"))
        try first.save()

        let second = ModelContext(try ConspireStore.container(at: url))
        #expect(try second.fetch(FetchDescriptor<DocumentEntity>()).count == 1)
        #expect(try second.fetch(FetchDescriptor<SpaceEntity>()).count == 1)
        #expect(try second.fetch(FetchDescriptor<BoardEntity>()).count == 1)
    }
}
