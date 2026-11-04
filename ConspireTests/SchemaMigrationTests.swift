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
}
