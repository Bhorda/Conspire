//
//  SpaceTests.swift
//  ConspireTests
//

import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import Conspire

@MainActor
struct SpaceMigrationTests {

    /// A store as it looked before spaces existed: boards with a nil
    /// `projectID`. These tests are the ones standing between the user and a
    /// third data loss, so they work on a real file-backed store.
    private func legacyStore(boardNames: [String]) throws -> TemporaryStore {
        let temp = try TemporaryStore(bootstrap: false)
        let context = temp.service.context!
        for name in boardNames {
            let board = BoardEntity(name: name)
            board.projectID = nil
            context.insert(board)
        }
        try context.save()
        return temp
    }

    @Test func legacyBoardsAreAdoptedByOneSpace() throws {
        let temp = try legacyStore(boardNames: ["Alpha", "Beta", "Gamma"])
        temp.service.bootstrap()

        #expect(temp.service.spaces.count == 1)
        #expect(temp.service.activeSpaceID != nil)
        // Every board kept its name and is now in that space.
        #expect(Set(temp.service.boards.map(\.name)) == ["Alpha", "Beta", "Gamma"])
        #expect(temp.service.spaces.first?.boardCount == 3)
    }

    @Test func migrationNeverLosesABoard() throws {
        let temp = try legacyStore(boardNames: ["Alpha", "Beta", "Gamma"])
        let before = try temp.service.context!.fetch(FetchDescriptor<BoardEntity>()).count
        temp.service.bootstrap()
        let after = try temp.service.context!.fetch(FetchDescriptor<BoardEntity>()).count
        #expect(before == 3)
        #expect(after == 3)
    }

    /// Bootstrap runs on every launch, so a second pass must be a no-op rather
    /// than minting another space and moving everything into it.
    @Test func migrationIsIdempotent() throws {
        let temp = try legacyStore(boardNames: ["Alpha", "Beta"])
        temp.service.bootstrap()
        let projectID = temp.service.activeSpaceID

        temp.service.bootstrap()

        #expect(temp.service.spaces.count == 1)
        #expect(temp.service.activeSpaceID == projectID)
        #expect(temp.service.boards.count == 2)
    }

    @Test func aBoardAlreadyInASpaceIsLeftAlone() throws {
        let temp = try TemporaryStore(bootstrap: false)
        let context = temp.service.context!
        let keeper = ProjectEntity(name: "Keeper")
        context.insert(keeper)
        context.insert(BoardEntity(name: "Mine", projectID: keeper.id))
        try context.save()

        temp.service.bootstrap()

        #expect(temp.service.spaces.count == 1)
        #expect(temp.service.boards.first?.name == "Mine")
    }

    @Test func anEmptyStoreGetsASpaceAndABoard() throws {
        let temp = try TemporaryStore(bootstrap: false)
        temp.service.bootstrap()

        #expect(temp.service.spaces.count == 1)
        #expect(temp.service.boards.count == 1)
        #expect(temp.service.activeBoardID != nil)
    }

    /// The migration touches the user's real store, so it has to hold up across
    /// a genuine reopen rather than only in the session that ran it.
    @Test func adoptionSurvivesAReopen() throws {
        let temp = try legacyStore(boardNames: ["Alpha", "Beta"])
        temp.service.bootstrap()

        let reread = try temp.reopen()
        let boards = try reread.fetch(FetchDescriptor<BoardEntity>())
        let spaces = try reread.fetch(FetchDescriptor<ProjectEntity>())

        #expect(spaces.count == 1)
        #expect(boards.count == 2)
        #expect(boards.allSatisfy { $0.projectID == spaces.first?.id })
    }
}

@MainActor
struct SpaceScopingTests {

    @Test func boardsAreScopedToTheActiveSpace() throws {
        let temp = try TemporaryStore()
        let firstSpace = temp.service.activeSpaceID
        temp.service.createBoard()
        #expect(temp.service.boards.count == 2)

        temp.service.createSpace()
        let secondSpace = temp.service.activeSpaceID
        #expect(secondSpace != firstSpace)
        // A new space starts with one board of its own, not the other's.
        #expect(temp.service.boards.count == 1)

        temp.service.selectSpace(id: firstSpace!)
        #expect(temp.service.boards.count == 2)
    }

    @Test func switchingSpaceSelectsABoardInIt() throws {
        let temp = try TemporaryStore()
        temp.service.createSpace()
        let second = temp.service.activeSpaceID!

        let selected = temp.service.activeBoardID
        #expect(selected != nil)
        #expect(temp.service.boards.contains { $0.id == selected })
        #expect(temp.service.activeSpaceID == second)
    }

    @Test func renamingASpaceShowsImmediately() throws {
        let temp = try TemporaryStore()
        let id = temp.service.activeSpaceID!
        temp.service.renameSpace(id: id, name: "  Fieldwork  ")
        #expect(temp.service.activeSpaceName == "Fieldwork")
        #expect(temp.service.spaces.first?.name == "Fieldwork")
    }

    @Test func anEmptyRenameIsIgnored() throws {
        let temp = try TemporaryStore()
        let id = temp.service.activeSpaceID!
        let original = temp.service.activeSpaceName
        temp.service.renameSpace(id: id, name: "   ")
        #expect(temp.service.activeSpaceName == original)
    }

    @Test func theLastSpaceCannotBeDeleted() throws {
        let temp = try TemporaryStore()
        let id = temp.service.activeSpaceID!
        temp.service.deleteSpace(id: id)
        #expect(temp.service.spaces.count == 1)
        #expect(temp.service.activeSpaceID == id)
    }

    @Test func deletingASpaceTakesItsBoardsAndLeavesTheOthers() throws {
        let temp = try TemporaryStore()
        let keep = temp.service.activeSpaceID!
        temp.service.createBoard()

        temp.service.createSpace()
        let doomed = temp.service.activeSpaceID!
        temp.service.createBoard()
        let doomedBoardIDs = Set(temp.service.boards.map(\.id))

        temp.service.deleteSpace(id: doomed)

        #expect(temp.service.spaces.count == 1)
        #expect(temp.service.activeSpaceID == keep)
        #expect(temp.service.boards.count == 2)
        #expect(temp.service.boards.allSatisfy { !doomedBoardIDs.contains($0.id) })

        let remaining = try temp.service.context!.fetch(FetchDescriptor<BoardEntity>())
        #expect(remaining.allSatisfy { $0.projectID == keep })
    }

    /// Fields, links, images and pins hang off a `boardID` rather than a
    /// SwiftData relationship, so nothing cascades to them. Before this they
    /// accumulated invisibly whenever a board went.
    @Test func deletingABoardTakesWhatWasOnIt() throws {
        let temp = try TemporaryStore()
        let boardID = temp.service.activeBoardID!
        temp.service.createBoard()

        temp.store.activeBoardID = boardID
        temp.store.placementMode = .field
        temp.store.fieldDraftStroke = (0..<48).map { i in
            let a = CGFloat(i) / 48 * .pi * 2
            return CGPoint(x: 200 + cos(a) * 60, y: 200 + sin(a) * 60)
        }
        temp.store.endFieldStroke()
        #expect(try temp.service.context!.fetch(FetchDescriptor<FieldEntity>()).count == 1)

        temp.service.deleteBoard(id: boardID)

        #expect(try temp.service.context!.fetch(FetchDescriptor<FieldEntity>()).isEmpty)
    }
}
