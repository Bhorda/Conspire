//
//  LibraryDragTests.swift
//  ConspireTests
//

import Foundation
import Testing
@testable import Conspire

/// What a dragged library item carries.
///
/// The decoding half is what a drop destination runs through the type's
/// importing representation — for a long time there was no importing
/// representation at all, so dragging a code onto another code did nothing,
/// and nothing here noticed because nothing here existed.
struct LibraryDragTests {
    @Test func aPayloadSurvivesTheRoundTrip() throws {
        let id = UUID()
        let payload = LibraryDragPayload(kind: .text, resourceID: id)

        let decoded = try #require(LibraryDragPayload(encoded: payload.encoded))

        #expect(decoded == payload)
        #expect(decoded.kind == .text)
        #expect(decoded.resourceID == id)
    }

    @Test func bothKindsTravel() throws {
        for kind in [LibraryDragPayload.Kind.text, .image] {
            let payload = LibraryDragPayload(kind: kind, resourceID: UUID())
            let decoded = try #require(LibraryDragPayload(encoded: payload.encoded))
            #expect(decoded.kind == kind)
        }
    }

    /// Dropping a word from somewhere else has to be refused, not guessed at.
    @Test func foreignTextIsNotALibraryItem() {
        #expect(LibraryDragPayload(encoded: "accepting fatigue") == nil)
        #expect(LibraryDragPayload(encoded: "") == nil)
        #expect(LibraryDragPayload(encoded: "https://example.com/thing") == nil)
    }

    @Test func ourSchemeWithRubbishInsideIsStillRefused() {
        #expect(LibraryDragPayload(encoded: "conspire-library://text/not-a-uuid") == nil)
        #expect(LibraryDragPayload(encoded: "conspire-library://sound/\(UUID().uuidString)") == nil)
        #expect(LibraryDragPayload(encoded: "conspire-library://text") == nil)
    }

    /// Whitespace comes along when a string crosses a drag boundary.
    @Test func surroundingWhitespaceIsTolerated() throws {
        let payload = LibraryDragPayload(kind: .image, resourceID: UUID())

        let decoded = try #require(LibraryDragPayload(encoded: "\n  \(payload.encoded)  \n"))

        #expect(decoded == payload)
    }

    /// The canvas decodes through its own type, which has to keep agreeing
    /// with this one.
    @Test func theCanvasReadsTheSamePayload() throws {
        let payload = LibraryDragPayload(kind: .text, resourceID: UUID())

        let drop = CanvasDrop.libraryItem(payload)
        guard case .libraryItem(let carried) = drop else {
            Issue.record("a library item stopped being one")
            return
        }

        #expect(carried == payload)
        #expect(LibraryDragPayload(encoded: payload.encoded) == payload)
    }
}
