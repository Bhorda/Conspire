//
//  CanvasCursorTests.swift
//  ConspireTests
//

import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Conspire

/// The cursor is one decision table in the store rather than `NSCursor` calls
/// spread through the views, so it can be read as a table here. The order is
/// the point: what you are already doing, then what you are about to do, then
/// what happens to be underneath.
@MainActor
struct CanvasCursorTests {
    private let everything: [CursorTarget] = [
        .canvas, .note, .image, .imageResizeHandle, .fieldOutline, .pin,
    ]

    // MARK: - The hand

    @Test func anEmptyHandOverEmptyCanvasIsJustTheArrow() {
        let store = WhiteboardStore()
        #expect(store.cursor(over: .canvas) == .arrow)
    }

    @Test func theHandOffersToGrabWhatItIsOver() {
        let store = WhiteboardStore()
        #expect(store.cursor(over: .note) == .grab)
        #expect(store.cursor(over: .image) == .grab)
        #expect(store.cursor(over: .fieldOutline) == .grab)
        #expect(store.cursor(over: .pin) == .grab)
    }

    /// The one place a system style other than the hands fits.
    @Test func aPicturesCornerSaysItResizes() {
        #expect(WhiteboardStore().cursor(over: .imageResizeHandle) == .resizeCorner)
    }

    // MARK: - A tool in hand outranks what is underneath

    /// With a tool up the click is going to make something wherever it lands,
    /// so the pointer says which tool rather than what it is hovering.
    @Test func aToolShowsItselfOverEverything() {
        let store = WhiteboardStore()

        store.placementMode = .field
        for target in everything {
            #expect(store.cursor(over: target) == .pencil, "field tool over \(target)")
        }

        store.placementMode = .string
        for target in everything {
            #expect(store.cursor(over: target) == .crosshair, "string tool over \(target)")
        }

        // The note tool keeps the arrow: its badge beside the pointer is the
        // sign, and there is no shape that means "a note lands here".
        store.placementMode = .note
        for target in everything {
            #expect(store.cursor(over: target) == .arrow, "note tool over \(target)")
        }
    }

    // MARK: - A full hand

    /// Holding notes means the click puts them down, wherever it lands — the
    /// same rule the interaction layers follow.
    @Test func carryingShowsTheArrowOverEverything() throws {
        let temp = try TemporaryStore()
        let store = temp.store
        _ = temp.service.createNote(atWorldCenter: CGPoint(x: 100, y: 100), colour: 0)
        let group = try #require(store.activeGroups.first)
        store.pickUp(groupID: group.id, modifiers: .none)
        #expect(store.isCarrying)

        for target in everything {
            #expect(store.cursor(over: target) == .arrow, "carrying over \(target)")
        }
    }

    // MARK: - Mid-gesture

    /// Reshaping outranks even a tool: you are holding this one thing, and the
    /// pointer should not change under you because the shape moved somewhere
    /// else.
    @Test func reshapingShowsTheClosedHandOverEverything() {
        let store = WhiteboardStore()
        store.fields = [Field(ring: ring(), colourIndex: 0, label: "F")]
        store.fieldBrushRadius = 150
        store.beginFieldGesture(atRoot: CGPoint(x: 240, y: 200))
        #expect(store.isReshapingSomething, "the gesture did not start")

        // Even with the pencil up, which otherwise wins.
        store.placementMode = .field
        for target in everything {
            #expect(store.cursor(over: target) == .grabbing, "reshaping over \(target)")
        }
    }

    @Test func thePointerGoesBackWhenTheGestureEnds() {
        let store = WhiteboardStore()
        store.fields = [Field(ring: ring(), colourIndex: 0, label: "F")]
        store.beginFieldGesture(atRoot: CGPoint(x: 240, y: 200))
        store.endFieldGesture()

        #expect(!store.isReshapingSomething)
        #expect(store.cursor(over: .canvas) == .arrow)
    }

    /// A note drag is deliberately not in `isReshapingSomething` — the card
    /// owns that one, because its gesture knows before the store does.
    @Test func aNoteDragIsNotTheStoresToReport() throws {
        let temp = try TemporaryStore()
        _ = temp.service.createNote(atWorldCenter: CGPoint(x: 100, y: 100), colour: 0)
        let group = try #require(temp.store.activeGroups.first)

        temp.store.beginDrag(
            groupID: group.id, atRootPoint: CGPoint(x: 100, y: 100), modifiers: .none
        )
        #expect(!temp.store.isReshapingSomething)
    }

    // MARK: - Mapping to macOS

    /// Custom images cost the user their Accessibility pointer settings, so the
    /// rule is that only a tool you deliberately picked up may do that —
    /// moving the mouse around with an empty hand never does.
    @Test func onlyADeliberatelyChosenToolReplacesTheSystemPointer() {
        let store = WhiteboardStore()
        for target in everything {
            #expect(
                !store.cursor(over: target).usesCustomImage,
                "the empty hand replaced the pointer over \(target)"
            )
        }

        store.fields = [Field(ring: ring(), colourIndex: 0, label: "F")]
        store.beginFieldGesture(atRoot: CGPoint(x: 240, y: 200))
        #expect(!store.cursor(over: .fieldOutline).usesCustomImage, "reshaping replaced it")
        store.endFieldGesture()

        // The pencil is the only one with no system equivalent.
        store.placementMode = .field
        #expect(store.cursor(over: .canvas).usesCustomImage)
        store.placementMode = .string
        #expect(
            !store.cursor(over: .canvas).usesCustomImage,
            "the crosshair is a system style — `rectSelection` — so it should not be an image"
        )
        store.placementMode = .note
        #expect(!store.cursor(over: .canvas).usesCustomImage, "the note tool needs no image")
    }

    private func ring() -> FieldRing {
        FieldGeometry.normalize((0..<64).map { i in
            let a = CGFloat(i) / 64 * .pi * 2
            return CGPoint(x: 200 + cos(a) * 160, y: 200 + sin(a) * 160)
        }, passes: 1)
    }
}
