//
//  InteractionConsistencyTests.swift
//  ConspireTests
//

import CoreGraphics
import Foundation
import Testing
@testable import Conspire

// MARK: - Selection is exclusive

/// Four kinds of object each had their own selected-id, and each `select…`
/// cleared a different subset of the others. These are the combinations that
/// were actually wrong, written as the rule rather than as the bugs: whatever
/// you select, nothing else stays selected.
@MainActor
struct SelectionExclusivityTests {

    /// Every pair, both ways round, rather than the handful that were broken —
    /// the funnel is only worth having if it holds for all of them.
    @Test func onlyOneThingIsEverSelected() throws {
        let temp = try TemporaryStore()
        let store = temp.store
        let noteID = temp.service.createNote(atWorldCenter: .zero, colour: 0)!
        let asset = temp.placeImage(at: CGPoint(x: 500, y: 500))!
        store.placementMode = .field
        store.fieldDraftStroke = (0..<48).map { i in
            let a = CGFloat(i) / 48 * .pi * 2
            return CGPoint(x: 900 + cos(a) * 60, y: 900 + sin(a) * 60)
        }
        store.endFieldStroke()
        let fieldID = try #require(store.fields.first?.id)
        let link = Link(from: .note(noteID), to: .note(UUID()), colorIndex: 0)
        store.links[link.id] = link

        let selectors: [(name: String, apply: () -> Void, held: () -> Bool)] = [
            ("note", { store.selectNote(noteID) }, { store.selectedNoteID != nil }),
            ("image", { store.selectImage(asset.id) }, { store.selectedImageID != nil }),
            ("field", { store.selectField(fieldID) }, { store.selectedFieldID != nil }),
            ("link", { store.selectLink(link.id) }, { store.selectedLinkID != nil }),
        ]

        for first in selectors {
            for second in selectors where second.name != first.name {
                first.apply()
                second.apply()
                #expect(second.held(), "selecting the \(second.name) did not take")
                #expect(
                    !first.held(),
                    "the \(first.name) stayed selected after the \(second.name) was"
                )
            }
        }
    }

    /// The one the user saw: an image stayed outlined while they typed.
    @Test func editingANoteClearsEverythingElse() throws {
        let temp = try TemporaryStore()
        let noteID = temp.service.createNote(atWorldCenter: .zero, colour: 0)!
        let asset = temp.placeImage(at: CGPoint(x: 500, y: 500))!

        temp.store.selectImage(asset.id)
        temp.store.startEditing(note: noteID)

        #expect(temp.store.editingNoteID == noteID)
        #expect(temp.store.selectedImageID == nil)
    }

    /// And the other way: picking something up off the canvas commits the words.
    @Test func selectingSomethingElseEndsEditing() throws {
        let temp = try TemporaryStore()
        let noteID = temp.service.createNote(atWorldCenter: .zero, colour: 0)!
        let asset = temp.placeImage(at: CGPoint(x: 500, y: 500))!

        temp.store.startEditing(note: noteID)
        temp.store.selectImage(asset.id)

        #expect(temp.store.editingNoteID == nil)
        #expect(temp.store.selectedImageID == asset.id)
    }

    @Test func clearSelectionAlsoStopsEditing() throws {
        let temp = try TemporaryStore()
        let noteID = temp.service.createNote(atWorldCenter: .zero, colour: 0)!

        temp.store.startEditing(note: noteID)
        temp.store.clearSelection()

        #expect(temp.store.editingNoteID == nil)
        #expect(!temp.store.hasSelection)
    }

    /// `handleBackgroundPrimaryTap` reads "was editing" to decide whether the
    /// click was a commit or a creation, and the clear now ends editing — so
    /// the read has to come first or the note tool makes a second note.
    @Test func committingWordsOnTheBackgroundDoesNotAlsoCreate() throws {
        let temp = try TemporaryStore()
        temp.store.placementMode = .note
        temp.store.handleBackgroundPrimaryTap(atRootPoint: CGPoint(x: 40, y: 40), modifiers: .none)
        let firstNote = try #require(temp.store.editingNoteID)

        temp.store.placementMode = .note
        temp.store.handleBackgroundPrimaryTap(atRootPoint: CGPoint(x: 300, y: 300), modifiers: .none)

        #expect(temp.store.editingNoteID == nil, "the click should have committed, not created")
        #expect(temp.store.activeNotesByID[firstNote] != nil)
        #expect(temp.store.activeGroups.count == 1)
    }
}

// MARK: - A click on a note acts at once

/// The inspector used to arrive a third of a second late, because a `count: 2`
/// tap gesture beside a plain one holds the single tap back until it knows no
/// second click is coming. The store counts clicks instead.
@MainActor
struct NoteClickIntentTests {
    private let noteA = UUID()
    private let noteB = UUID()

    @Test func theFirstClickSelects() {
        #expect(WhiteboardStore().noteClickIntent(for: noteA) == .select)
    }

    @Test func aSecondClickOnTheSameNoteEdits() {
        let store = WhiteboardStore()
        let t = Date()
        #expect(store.noteClickIntent(for: noteA, at: t) == .select)
        #expect(store.noteClickIntent(for: noteA, at: t.addingTimeInterval(0.1)) == .edit)
    }

    @Test func aSlowSecondClickSelectsAgain() {
        let store = WhiteboardStore()
        let t = Date()
        _ = store.noteClickIntent(for: noteA, at: t)
        #expect(store.noteClickIntent(for: noteA, at: t.addingTimeInterval(2)) == .select)
    }

    @Test func aFastClickOnADifferentNoteSelectsIt() {
        let store = WhiteboardStore()
        let t = Date()
        _ = store.noteClickIntent(for: noteA, at: t)
        #expect(store.noteClickIntent(for: noteB, at: t.addingTimeInterval(0.05)) == .select)
    }

    /// A triple-click is not two edits: the pair is consumed, so the third
    /// click starts counting again.
    @Test func theThirdClickStartsOver() {
        let store = WhiteboardStore()
        let t = Date()
        _ = store.noteClickIntent(for: noteA, at: t)
        _ = store.noteClickIntent(for: noteA, at: t.addingTimeInterval(0.05))
        #expect(store.noteClickIntent(for: noteA, at: t.addingTimeInterval(0.1)) == .select)
    }
}

// MARK: - Carrying

/// Holding notes is meant to trump every other interaction. It did not: the
/// pointer offset was measured in screen points while the cards grew with the
/// zoom, and three interaction layers claimed the click that was meant to put
/// the pile down.
@MainActor
struct CarryMechanicsTests {

    /// The property that was wrong. The gap between the pointer and the pile is
    /// now a fixed distance in world units, so on screen it grows with the
    /// cards instead of being swallowed by them.
    @Test func theCarryOffsetIsConstantInWorldUnits() {
        let cursor = CGPoint(x: 400, y: 300)
        let anchors = [0.25, 0.5, 1.0, 2.0, 4.0].map { scale in
            WhiteboardStore.carryAnchorWorld(
                cursorInRoot: cursor, pan: .zero, scale: CGFloat(scale)
            )
        }
        let cursorWorlds = [0.25, 0.5, 1.0, 2.0, 4.0].map { scale in
            CGPoint(x: cursor.x / CGFloat(scale), y: cursor.y / CGFloat(scale))
        }
        for (anchor, cursorWorld) in zip(anchors, cursorWorlds) {
            #expect(abs(anchor.x - cursorWorld.x - WhiteboardStyle.handFollowOffset.width) < 0.0001)
            #expect(
                abs(anchor.y - cursorWorld.y - WhiteboardStyle.handFollowOffset.height) < 0.0001
            )
        }
    }

    /// And the consequence, stated the way it is felt: at any zoom the pile
    /// clears the pointer by the same fraction of a card.
    @Test func thePileClearsThePointerByTheSameFractionOfACardAtAnyZoom() {
        let cursor = CGPoint(x: 400, y: 300)
        let gapsInCards: [CGFloat] = [0.3, 1.0, 3.0].map { scale in
            let anchor = WhiteboardStore.carryAnchorWorld(
                cursorInRoot: cursor, pan: .zero, scale: scale
            )
            let cursorWorld = CGPoint(x: cursor.x / scale, y: cursor.y / scale)
            // Anchor is the bottom-centre, so the card's left edge is half a
            // card to its left.
            let leftEdge = anchor.x - WhiteboardStyle.noteSize.width / 2
            return (leftEdge - cursorWorld.x) / WhiteboardStyle.noteSize.width
        }
        let first = gapsInCards[0]
        for gap in gapsInCards {
            #expect(abs(gap - first) < 0.0001)
            #expect(gap > 0, "the pile would be sitting on the pointer")
        }
    }

    /// The bug as it was felt: a click on a picture selected the picture
    /// instead of putting the notes down. Placement itself is animated, so what
    /// is asserted here is the routing — which is the thing that was wrong.
    @Test func clickingAPictureWhileCarryingDoesNotSelectIt() throws {
        let temp = try TemporaryStore()
        let store = temp.store
        let asset = temp.placeImage(at: CGPoint(x: 400, y: 400))!
        _ = try #require(stageACarry(temp))
        // Picking the notes up is itself an interaction, so it let go of the
        // picture its own placement had selected.
        #expect(store.selectedImageID == nil)

        store.handleImageTap(asset.id, atNormalised: (u: 0.5, v: 0.5))

        #expect(store.selectedImageID == nil, "the click selected the picture instead")
    }

    /// The string tool's own job on a picture — pin this point and connect it —
    /// still loses to a hand that is full.
    @Test func carryingBeatsEvenTheStringTool() throws {
        let temp = try TemporaryStore()
        let store = temp.store
        let asset = temp.placeImage(at: CGPoint(x: 400, y: 400))!
        _ = try #require(stageACarry(temp))
        store.placementMode = .string

        store.handleImageTap(asset.id, atNormalised: (u: 0.5, v: 0.5))

        #expect(store.pins.isEmpty, "a pin was made while the hand was full")
    }

    /// The pile lands on the pointer, at any zoom. The offset is there so the
    /// cards do not cover the point being aimed at — the point is still the
    /// pointer, and the pile slides onto it as it lands.
    @Test func thePileLandsOnThePointer() throws {
        for scale in [CGFloat(0.4), 1, 2.5] {
            let temp = try TemporaryStore()
            let store = temp.store
            _ = try #require(stageACarry(temp))
            store.canvasScale = scale
            store.cursorInRoot = CGPoint(x: 640, y: 480)

            store.placeCarriedAtCursor(modifiers: .none)

            let pointerWorld = store.rootToWorld(store.cursorInRoot)
            let anchor = try #require(store.carriedGroup?.anchor)
            #expect(abs(anchor.x - pointerWorld.x) < 0.0001, "at \(scale)x")
            #expect(abs(anchor.y - pointerWorld.y) < 0.0001, "at \(scale)x")
        }
    }

    @Test func thereIsOneAnswerToAClickWhileCarrying() throws {
        let temp = try TemporaryStore()
        #expect(!temp.store.placeCarriedAtCursor(modifiers: .none), "nothing was in hand")
        _ = try #require(stageACarry(temp))
        #expect(temp.store.placeCarriedAtCursor(modifiers: .none))
    }

    /// Escape is documented as abandoning whatever is in progress, and a pile of
    /// notes in hand is the most in-progress thing on the board. It used to step
    /// straight over the carry to the selection underneath — so the test is
    /// that the selection survives the press that the carry consumed.
    @Test func escapeTakesTheCarryBeforeTheSelection() throws {
        let temp = try TemporaryStore()
        let store = temp.store
        let asset = temp.placeImage(at: CGPoint(x: 900, y: 900))!
        _ = try #require(stageACarry(temp))
        store.selectImage(asset.id)

        #expect(store.handleEscape())
        #expect(store.selectedImageID == asset.id, "Escape skipped the carry")

        // Nothing in hand: the next press is the selection's.
        store.handleDeleteHandShortcut()
        #expect(!store.isCarrying)
        #expect(store.handleEscape())
        #expect(store.selectedImageID == nil)
    }

    @Test func escapeStillFallsThroughWithNothingToDo() throws {
        let temp = try TemporaryStore()
        #expect(!temp.store.handleEscape())
    }

    /// Puts one group in the hand. Returns the carried group's id.
    private func stageACarry(_ temp: TemporaryStore) -> UUID? {
        let noteID = temp.service.createNote(atWorldCenter: CGPoint(x: 100, y: 100), colour: 0)
        guard noteID != nil, let group = temp.store.activeGroups.first else { return nil }
        temp.store.cursorInRoot = CGPoint(x: 200, y: 200)
        temp.store.pickUp(groupID: group.id, modifiers: .none)
        return temp.store.carriedGroup?.id
    }
}

// MARK: - The camera

/// Locating something moved the notes and the pictures separately: a SwiftUI
/// animation interpolates its own layers every frame but hands an
/// `NSViewRepresentable` only the destination, and the pictures are Core
/// Animation layers behind one. The store steps the camera itself now.
@MainActor
struct CameraAnimationTests {
    private let viewport = CGSize(width: 1000, height: 600)

    @Test func focusAimsAtThePanThatCentresThePoint() {
        let store = WhiteboardStore()
        let point = CGPoint(x: 900, y: 700)

        store.focus(worldPoint: point, viewportSize: viewport)

        let expected = WhiteboardStore.panCentring(
            worldPoint: point, viewportSize: viewport, scale: store.canvasScale
        )
        let target = store.cameraTarget
        #expect(target?.pan.width == expected.width)
        #expect(target?.pan.height == expected.height)
    }

    /// The point of stepping it: the move takes time rather than landing in one
    /// state change, which is what let the two halves of the canvas separate.
    @Test func theCameraDoesNotJumpStraightToTheTarget() {
        let store = WhiteboardStore()
        store.focus(worldPoint: CGPoint(x: 900, y: 700), viewportSize: viewport)
        #expect(store.canvasPan == .zero)
    }

    /// Arrival, without the wall clock. The loop that drives this is a sleep
    /// and a counter; the shape of the move is `cameraStep`, and checking it
    /// directly keeps the test off a timer that a busy machine would decide.
    @Test func theGlideStartsWhereItIsAndEndsOnTheTarget() {
        let from = (pan: CGSize(width: 10, height: 20), scale: CGFloat(1))
        let to = (pan: CGSize(width: -400, height: -400), scale: CGFloat(2.5))

        let first = WhiteboardStore.cameraStep(from: from, to: to, progress: 0)
        #expect(first.pan == from.pan)
        #expect(first.scale == from.scale)

        let last = WhiteboardStore.cameraStep(from: from, to: to, progress: 1)
        #expect(last.pan == to.pan)
        #expect(last.scale == to.scale)
    }

    /// Pan and scale move on one curve, so a locate that zooms does not slide
    /// and scale on two different schedules.
    @Test func panAndScaleShareOneCurve() {
        let from = (pan: CGSize(width: 0, height: 0), scale: CGFloat(1))
        let to = (pan: CGSize(width: 100, height: 200), scale: CGFloat(3))

        for progress in stride(from: CGFloat(0), through: 1, by: 0.1) {
            let step = WhiteboardStore.cameraStep(from: from, to: to, progress: progress)
            let panFraction = step.pan.width / 100
            let scaleFraction = (step.scale - 1) / 2
            #expect(abs(panFraction - scaleFraction) < 0.0001)
            #expect(abs(step.pan.height / 200 - panFraction) < 0.0001)
        }
    }

    @Test func theGlideNeverGoesBackwards() {
        let from = (pan: CGSize.zero, scale: CGFloat(1))
        let to = (pan: CGSize(width: 500, height: 0), scale: CGFloat(1))
        var previous: CGFloat = -1
        for frame in 0...21 {
            let step = WhiteboardStore.cameraStep(
                from: from, to: to, progress: CGFloat(frame) / 21
            )
            #expect(step.pan.width >= previous)
            previous = step.pan.width
        }
        #expect(abs(previous - 500) < 0.0001)
    }

    /// A hand on the trackpad beats a glide that is still running, or the two
    /// fight over the same value.
    @Test func aPanCancelsTheGlide() {
        let store = WhiteboardStore()
        store.focus(worldPoint: CGPoint(x: 900, y: 700), viewportSize: viewport)
        #expect(store.cameraTarget != nil)

        store.applyPan(CGSize(width: 10, height: 0))

        #expect(store.cameraTarget == nil)
        #expect(store.canvasPan.width == 10)
    }

    @Test func aZoomCancelsTheGlide() {
        let store = WhiteboardStore()
        store.focus(worldPoint: CGPoint(x: 900, y: 700), viewportSize: viewport)

        store.applyZoom(magnification: 0.3, atRootPoint: CGPoint(x: 500, y: 300))

        #expect(store.cameraTarget == nil)
    }

    @Test func smoothstepStartsAndEndsFlat() {
        #expect(WhiteboardStore.easeInOut(0) == 0)
        #expect(WhiteboardStore.easeInOut(1) == 1)
        #expect(abs(WhiteboardStore.easeInOut(0.5) - 0.5) < 0.0001)
        // Clamped, so a stray frame index cannot overshoot the destination.
        #expect(WhiteboardStore.easeInOut(-1) == 0)
        #expect(WhiteboardStore.easeInOut(2) == 1)
    }

}

// MARK: - Strings over pictures

/// Strings are drawn without hit-testing and picked by world position from the
/// canvas below, but a picture's interaction layer sits above them — so a
/// string crossing a photo highlighted under the pointer and then selected the
/// photo when clicked.
@MainActor
struct StringOverPictureTests {

    /// Two real notes with a string between them, and a picture sitting on the
    /// middle of that string — the arrangement where the picture used to take
    /// the click.
    private func boardWithAStringUnderAPicture() throws
        -> (store: WhiteboardStore, asset: ImageAsset, link: Link) {
        let temp = try TemporaryStore()
        let store = temp.store
        let left = try #require(temp.service.createNote(atWorldCenter: CGPoint(x: -400, y: 0), colour: 0))
        let right = try #require(temp.service.createNote(atWorldCenter: CGPoint(x: 800, y: 0), colour: 0))

        let link = Link(from: .note(left), to: .note(right), colorIndex: 0)
        store.links[link.id] = link
        // Where the string actually runs, rather than where a straight line
        // between the notes would: it is a quad curve, so this is its own
        // midpoint at t = 0.5.
        let geo = try #require(store.curveGeometry(for: link))
        let middle = CGPoint(
            x: 0.25 * geo.a.x + 0.5 * geo.control.x + 0.25 * geo.b.x,
            y: 0.25 * geo.a.y + 0.5 * geo.control.y + 0.25 * geo.b.y
        )

        let asset = ImageAsset(
            worldRect: CGRect(x: middle.x - 200, y: middle.y - 100, width: 400, height: 200),
            zOrder: 0,
            nativePixelSize: CGSize(width: 400, height: 200),
            displayPixelCap: 400
        )
        store.images = [asset]
        return (store, asset, link)
    }

    @Test func clickingAStringWhereItCrossesAPictureSelectsTheString() throws {
        let (store, asset, link) = try boardWithAStringUnderAPicture()

        // Dead centre of the picture, which is where the string runs.
        store.handleImageTap(asset.id, atNormalised: (u: 0.5, v: 0.5))

        #expect(store.selectedLinkID == link.id)
        #expect(store.selectedImageID == nil, "the picture took the click")
    }

    @Test func clickingThePictureAwayFromTheStringStillSelectsThePicture() throws {
        let (store, asset, _) = try boardWithAStringUnderAPicture()

        // Top edge, well clear of a string across the middle.
        store.handleImageTap(asset.id, atNormalised: (u: 0.5, v: 0.02))

        #expect(store.selectedImageID == asset.id)
        #expect(store.selectedLinkID == nil)
    }

    /// The string tool still wins: with it up, a click on a picture pins the
    /// point, string underneath or not.
    @Test func theStringToolStillOutranksAStringUnderneath() throws {
        let (store, asset, _) = try boardWithAStringUnderAPicture()
        store.placementMode = .string

        store.handleImageTap(asset.id, atNormalised: (u: 0.5, v: 0.5))

        #expect(store.pins.count == 1, "the click did not pin")
        #expect(store.selectedLinkID == nil)
    }
}

// MARK: - A pinned string's animation

/// Every pinned string used to snap into place, whatever was moving — which
/// showed as a string jumping to its destination while the notes it joined were
/// still gliding there.
@MainActor
struct PinnedStringAnimationTests {

    private func pinnedLink(_ store: WhiteboardStore) -> Link {
        let asset = ImageAsset(
            worldRect: CGRect(x: 0, y: 0, width: 400, height: 200),
            zOrder: 0,
            nativePixelSize: CGSize(width: 400, height: 200),
            displayPixelCap: 400
        )
        store.images = [asset]
        let pin = ImagePin(imageID: asset.id, u: 0.5, v: 0.5)
        store.pins = [pin.id: pin]
        return Link(from: .pin(pin.id), to: .note(UUID()), colorIndex: 0)
    }

    @Test func aPinnedStringEasesWhileItIsTheNoteThatIsMoving() {
        let store = WhiteboardStore()
        #expect(!store.linkTracksExactly(pinnedLink(store)))
    }

    @Test func aPinnedStringTracksExactlyWhileThePictureIsMoving() {
        let store = WhiteboardStore()
        let link = pinnedLink(store)
        store.beginImageMove(id: store.images[0].id, atWorld: CGPoint(x: 10, y: 10))

        #expect(store.linkTracksExactly(link))

        store.endImageGesture()
        #expect(!store.linkTracksExactly(link))
    }

    /// A string between two notes never tracks exactly, whatever is happening.
    @Test func anUnpinnedStringAlwaysEases() {
        let store = WhiteboardStore()
        let link = Link(from: .note(UUID()), to: .note(UUID()), colorIndex: 0)
        #expect(!store.linkTracksExactly(link))

        store.fields = [Field(ring: FieldGeometry.normalize((0..<48).map { i in
            let a = CGFloat(i) / 48 * .pi * 2
            return CGPoint(x: 200 + cos(a) * 120, y: 200 + sin(a) * 120)
        }, passes: 1), colourIndex: 0, label: "F")]
        store.beginFieldGesture(atRoot: CGPoint(x: 320, y: 200))
        #expect(!store.linkTracksExactly(link))
    }
}

// MARK: - Where a string meets a note

/// A string used to run to the middle of the card, where the card itself hid
/// it: it disappeared behind the note and came out the other side. It is tied
/// to the top edge now, and that knot is drawn.
@MainActor
struct StringKnotTests {

    @Test func aStringIsTiedToTheTopOfTheCardNotItsMiddle() throws {
        let temp = try TemporaryStore()
        let noteID = try #require(
            temp.service.createNote(atWorldCenter: CGPoint(x: 300, y: 300), colour: 0)
        )
        let anchor = try #require(temp.store.anchorPoint(for: .note(noteID)))

        let group = try #require(temp.store.activeGroups.first)
        let rect = BoardLayout.noteWorldRect(
            group: NoteGroup(
                id: group.id, anchor: group.anchor, zOrder: group.zOrder, noteIDs: group.noteIDs
            ),
            noteIndex: 0
        )
        #expect(abs(anchor.x - rect.midX) < 0.0001, "not in the middle horizontally")
        #expect(abs(anchor.y - rect.minY) < 0.0001, "not on the top edge")
    }

    @Test func onlyNotesWithAStringGetAKnot() throws {
        let temp = try TemporaryStore()
        let strung = try #require(temp.service.createNote(atWorldCenter: .zero, colour: 0))
        _ = try #require(
            temp.service.createNote(atWorldCenter: CGPoint(x: 900, y: 900), colour: 0)
        )
        #expect(temp.store.stringKnots().isEmpty, "a bare note should have no knot")

        let link = Link(from: .note(strung), to: .note(UUID()), colorIndex: 0)
        temp.store.links[link.id] = link

        // One knot: the far end is a note that is not on this board.
        #expect(temp.store.stringKnots().count == 1)
    }

    /// The first end of a string being drawn is marked before the second is
    /// chosen, so it is clear where it started from.
    @Test func theEndOfAStringBeingDrawnIsMarked() throws {
        let temp = try TemporaryStore()
        let noteID = try #require(temp.service.createNote(atWorldCenter: .zero, colour: 0))

        temp.store.beginLink(from: .note(noteID))
        #expect(temp.store.stringKnots().count == 1)
    }

    /// Pins already have their own marks; a knot on top of one would be two
    /// dots in the same place.
    @Test func aPinIsNotAlsoGivenAKnot() {
        let store = WhiteboardStore()
        let asset = ImageAsset(
            worldRect: CGRect(x: 0, y: 0, width: 400, height: 200),
            zOrder: 0,
            nativePixelSize: CGSize(width: 400, height: 200),
            displayPixelCap: 400
        )
        store.images = [asset]
        let pin = ImagePin(imageID: asset.id, u: 0.5, v: 0.5)
        store.pins = [pin.id: pin]
        let link = Link(from: .pin(pin.id), to: .note(UUID()), colorIndex: 0)
        store.links[link.id] = link

        #expect(store.stringKnots().isEmpty)
    }

    /// Pointing at a note used to light up every string tied to it, because the
    /// string's last stretch runs right up to the card.
    @Test func pointingAtANoteDoesNotHighlightItsStrings() throws {
        let temp = try TemporaryStore()
        let store = temp.store
        let left = try #require(temp.service.createNote(atWorldCenter: CGPoint(x: 0, y: 0), colour: 0))
        let right = try #require(
            temp.service.createNote(atWorldCenter: CGPoint(x: 600, y: 0), colour: 0)
        )
        let link = Link(from: .note(left), to: .note(right), colorIndex: 0)
        store.links[link.id] = link

        // On the string, between the two notes: it highlights.
        let middle = try #require(store.midpoint(of: link))
        store.updateCursor(CGPoint(x: middle.x, y: middle.y))
        #expect(store.hoveredLinkID == link.id, "the string should highlight on its own")

        // Just inside the card the string is tied to, close enough to the knot
        // that the string would otherwise be picked: the note wins.
        let anchor = try #require(store.anchorPoint(for: .note(left)))
        store.updateCursor(CGPoint(x: anchor.x, y: anchor.y + 6))
        #expect(store.hoveredLinkID == nil, "the note's own string lit up")
        #expect(store.hoveredGroupID != nil, "and the note itself was not hovered")
    }

    // MARK: - One pin per pile

    /// A stack of the given size at `anchor`, as one group.
    private func makeStack(_ temp: TemporaryStore, of count: Int, at anchor: CGPoint) -> NoteGroup {
        var ids: [UUID] = []
        for i in 0..<count {
            ids.append(
                temp.service.createNote(
                    atWorldCenter: CGPoint(x: anchor.x + CGFloat(i) * 400, y: anchor.y),
                    colour: 0
                )!
            )
        }
        let stack = NoteGroup(id: UUID(), anchor: anchor, zOrder: 0, noteIDs: ids)
        temp.service.replaceBoardGroups([stack])
        return stack
    }

    /// Each card in a pile sits at its own depth offset, so a string to each of
    /// three cards used to end at three different places around the pile. They
    /// are one pile; they get one pin.
    @Test func everyStringIntoAPileEndsAtTheSamePin() throws {
        let temp = try TemporaryStore()
        let stack = makeStack(temp, of: 3, at: CGPoint(x: 400, y: 400))

        let far = UUID()
        for nid in stack.noteIDs {
            let link = Link(from: .note(nid), to: .note(far), colorIndex: 0)
            temp.store.links[link.id] = link
        }

        let anchors = try stack.noteIDs.map { try #require(temp.store.anchorPoint(for: .note($0))) }
        for a in anchors.dropFirst() {
            #expect(a == anchors[0], "cards in one pile gave different anchors: \(anchors)")
        }
        #expect(temp.store.stringKnots().count == 1, "three strings into one pile drew three knots")
    }

    /// A string to the stack as a whole and a string to one of its cards are
    /// two strings to the same pile, so they share the pin too.
    @Test func aStackAndItsCardsShareOnePin() throws {
        let temp = try TemporaryStore()
        let stack = makeStack(temp, of: 2, at: CGPoint(x: 400, y: 400))

        let toStack = Link(from: .stack(stack.id), to: .note(UUID()), colorIndex: 0)
        let toCard = Link(from: .note(stack.noteIDs[0]), to: .note(UUID()), colorIndex: 0)
        temp.store.links[toStack.id] = toStack
        temp.store.links[toCard.id] = toCard

        #expect(
            temp.store.anchorPoint(for: .stack(stack.id))
                == temp.store.anchorPoint(for: .note(stack.noteIDs[0]))
        )
        #expect(temp.store.stringKnots().count == 1)
    }

    /// The reported bug: cycling a pile only changes which card is on top, and
    /// the strings should not notice. Before, the anchor was the clicked card's
    /// own depth offset, so every cycle flung the ends around the pile.
    @Test func cyclingAPileDoesNotMoveItsPin() throws {
        let temp = try TemporaryStore()
        let stack = makeStack(temp, of: 3, at: CGPoint(x: 400, y: 400))
        let nid = stack.noteIDs[0]
        let link = Link(from: .note(nid), to: .note(UUID()), colorIndex: 0)
        temp.store.links[link.id] = link

        let before = try #require(temp.store.anchorPoint(for: .note(nid)))
        temp.store.hoveredGroupID = stack.id
        temp.store.handleCycleForward()

        // The cycle really happened, and the pin did not move with it.
        #expect(temp.store.activeGroups.first?.noteIDs != stack.noteIDs, "nothing cycled")
        #expect(temp.store.anchorPoint(for: .note(nid)) == before)
        #expect(temp.store.stringKnots().first?.world == before)
    }

    /// On the card you can see, not buried under the pile. `stackDepthOffset`
    /// goes up the screen, so that is the last card, not the first.
    @Test func thePinIsOnTheTopCardOfThePile() throws {
        let temp = try TemporaryStore()
        let stack = makeStack(temp, of: 3, at: CGPoint(x: 400, y: 400))
        let anchor = try #require(temp.store.anchorPoint(for: .note(stack.noteIDs[0])))

        let top = BoardLayout.noteWorldRect(group: stack, noteIndex: 2)
        #expect(abs(anchor.x - top.midX) < 0.0001)
        #expect(abs(anchor.y - top.minY) < 0.0001)

        // And not inside any other card, which is what "buried" would mean.
        for i in 0..<2 {
            #expect(
                !BoardLayout.noteWorldRect(group: stack, noteIndex: i).contains(anchor),
                "the pin is under card \(i)"
            )
        }
    }

    /// Take a card off the pile and the pile keeps its own pin: the strings
    /// still tied to it stay where they are, and the card that left gets a pin
    /// of its own wherever it lands.
    @Test func aCardTakenOffThePileLeavesThePileItsPin() throws {
        let temp = try TemporaryStore()
        let store = temp.store
        let stack = makeStack(temp, of: 3, at: CGPoint(x: 400, y: 400))
        let staying = stack.noteIDs[0]
        let leaving = stack.noteIDs[2]
        for nid in [staying, leaving] {
            let link = Link(from: .note(nid), to: .note(UUID()), colorIndex: 0)
            store.links[link.id] = link
        }
        let pileBefore = try #require(store.anchorPoint(for: .note(staying)))

        // Shift picks the top card off on its own. A drag rather than a carry,
        // because `endDrag` commits the new board there and then.
        #expect(
            store.beginDrag(
                groupID: stack.id,
                atRootPoint: CGPoint(x: 400, y: 400),
                modifiers: InputModifiers(shift: true, command: false, option: false)
            )
        )
        store.endDrag(atRootPoint: CGPoint(x: 1_400, y: 900))

        let pileAfter = try #require(store.anchorPoint(for: .note(staying)))
        let movedTo = try #require(store.anchorPoint(for: .note(leaving)))

        #expect(movedTo != pileAfter, "both ends landed on the same pin")
        #expect(
            abs(pileAfter.x - pileBefore.x) < 12 && abs(pileAfter.y - pileBefore.y) < 12,
            "the pile's pin followed the card that left: \(pileBefore) → \(pileAfter)"
        )
        // Still on the pile's own top card, which is now the one below the one
        // that left.
        let pile = try #require(store.group(withID: stack.id))
        let top = BoardLayout.noteWorldRect(group: pile, noteIndex: pile.noteIDs.count - 1)
        #expect(abs(pileAfter.x - top.midX) < 0.0001 && abs(pileAfter.y - top.minY) < 0.0001)
        #expect(store.stringKnots().count == 2, "two piles, two pins")
    }

    /// What makes the knot stick to the card while both are moving: they are
    /// drawn from one world point, so one animation carries both. The knot used
    /// to be painted straight at wherever the pile *was*, which is why it
    /// arrived first and sat off the card until the card caught up.
    @Test func theKnotAndTheCardItPinsComeFromOneWorldPoint() throws {
        let temp = try TemporaryStore()
        let store = temp.store
        let stack = makeStack(temp, of: 2, at: CGPoint(x: 400, y: 400))
        let link = Link(from: .note(stack.noteIDs[0]), to: .note(UUID()), colorIndex: 0)
        store.links[link.id] = link

        func knotMatchesTopCard(_ note: String) throws {
            let knot = try #require(store.stringKnots().first)
            let top = try #require(
                store.noteDrawEntries.max(by: { $0.noteIndex < $1.noteIndex })
            )
            #expect(
                abs(knot.world.x - (top.worldTopLeft.x + WhiteboardStyle.noteSize.width / 2)) < 0.0001
                    && abs(knot.world.y - top.worldTopLeft.y) < 0.0001,
                "\(note): knot at \(knot.world), top card at \(top.worldTopLeft)"
            )
        }

        try knotMatchesTopCard("at rest")

        // And mid-carry, which is when the two were visibly apart.
        store.pickUp(groupID: stack.id, modifiers: .none)
        store.updateCursor(CGPoint(x: 900, y: 650))
        try knotMatchesTopCard("while carried")
    }

    /// The label sits here, and so does the inspector, so it had better be the
    /// curve's own middle rather than the middle of its bounding box.
    @Test func theMidpointIsTheCurvesOwn() {
        let store = WhiteboardStore()
        let asset = ImageAsset(
            worldRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            zOrder: 0,
            nativePixelSize: CGSize(width: 100, height: 100),
            displayPixelCap: 100
        )
        store.images = [asset]
        let a = ImagePin(imageID: asset.id, u: 0, v: 0)
        let b = ImagePin(imageID: asset.id, u: 1, v: 1)
        store.pins = [a.id: a, b.id: b]
        let link = Link(from: .pin(a.id), to: .pin(b.id), colorIndex: 0)

        let geo = store.curveGeometry(for: link)!
        let mid = store.midpoint(of: link)!
        let expected = CGPoint(
            x: 0.25 * geo.a.x + 0.5 * geo.control.x + 0.25 * geo.b.x,
            y: 0.25 * geo.a.y + 0.5 * geo.control.y + 0.25 * geo.b.y
        )
        #expect(abs(mid.x - expected.x) < 0.0001)
        #expect(abs(mid.y - expected.y) < 0.0001)
        // And the curve bows, so it is not the straight midpoint either.
        #expect(abs(mid.x - 50) > 0.5 || abs(mid.y - 50) > 0.5)
    }
}
