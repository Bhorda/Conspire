//
//  CanvasCursor.swift
//  Conspire
//

import SwiftUI

/// What the pointer should look like on the canvas.
///
/// A named set rather than `PointerStyle` values scattered through the views,
/// for two reasons. One decision table is testable and one place to read; and
/// the window's cursor is shared state, so it needs a single owner — the
/// previous arrangement pushed `NSCursor.closedHand` from inside a note's drag
/// handler and popped it again from three places, which is how a cursor gets
/// stuck.
enum CanvasCursor: Equatable {
    /// Nothing special to say.
    case arrow
    /// There is something here you could pick up or push.
    case grab
    /// You are moving something right now.
    case grabbing
    /// A tool that draws.
    case pencil
    /// Picking the exact point something attaches to.
    case crosshair
    /// The corner of a picture.
    case resizeCorner
}

/// What the pointer is over, as far as the cursor cares.
enum CursorTarget: Equatable {
    case canvas
    case note
    case image
    case imageResizeHandle
    case fieldOutline
    case pin
}

extension CanvasCursor {
    /// macOS's own pointer styles where one fits, an SF Symbol where none does.
    ///
    /// System styles are preferred deliberately: a custom image ignores
    /// System Settings → Accessibility → Pointer, so somebody who has enlarged
    /// or recoloured their pointer loses that for as long as the cursor is
    /// ours. Two of these have no system equivalent and are worth the cost;
    /// the rest do not need to pay it.
    var pointerStyle: PointerStyle {
        switch self {
        case .arrow:
            return .default
        case .grab:
            return .grabIdle
        case .grabbing:
            return .grabActive
        case .pencil:
            // `pencil`'s tip is at its lower left, which is where the point
            // lands on the canvas.
            return .image(Image(systemName: "pencil"), hotSpot: .bottomLeading)
        case .crosshair:
            return .image(Image(systemName: "plus"), hotSpot: .center)
        case .resizeCorner:
            return .frameResize(position: .bottomTrailing)
        }
    }
}

extension CanvasCursor {
    /// Whether this one replaces the system pointer with an image of ours.
    ///
    /// A custom image ignores System Settings → Accessibility → Pointer, so
    /// somebody who has enlarged or recoloured their pointer loses that while
    /// it is up. Worth it for a tool you have deliberately picked up; not worth
    /// it for moving the mouse around. Kept as a list so it stays short.
    var usesCustomImage: Bool {
        switch self {
        case .pencil, .crosshair: return true
        case .arrow, .grab, .grabbing, .resizeCorner: return false
        }
    }
}

extension View {
    /// The pointer over this view.
    func canvasPointer(_ cursor: CanvasCursor) -> some View {
        pointerStyle(cursor.pointerStyle)
    }
}

@MainActor
extension WhiteboardStore {

    /// The pointer, given what it is over.
    ///
    /// Read in view bodies, so the order is the order of what matters: what you
    /// are already doing, then what you are about to do, then what happens to
    /// be underneath.
    func cursor(over target: CursorTarget) -> CanvasCursor {
        // Mid-gesture outranks everything — you are holding this one.
        if isReshapingSomething { return .grabbing }

        // A tool in hand outranks what is under the pointer: the click is
        // going to make something wherever it lands, so the pointer says which
        // tool rather than what it is hovering.
        switch placementMode {
        case .field: return .pencil
        case .string: return .crosshair
        case .note: return .arrow
        case .hand: break
        }

        // A full hand is the same: the click puts the notes down.
        if isCarrying { return .arrow }

        switch target {
        case .canvas: return .arrow
        case .note, .image, .fieldOutline, .pin: return .grab
        case .imageResizeHandle: return .resizeCorner
        }
    }

    /// A field, image or pin is being dragged or reshaped.
    ///
    /// These three are plain stored properties rather than `@Published`, on
    /// purpose: they are rewritten every frame of a gesture and publishing them
    /// would re-render the world twice per frame. So this is not reactive by
    /// itself — but every one of those gestures moves something published on
    /// the same frame, which is what re-reads it. A press that never moves
    /// shows the open hand a moment longer, which is nothing to look at.
    ///
    /// A note drag is not here. `NoteCardView` owns that one, because it knows
    /// about its own drag before the store does.
    var isReshapingSomething: Bool {
        fieldGesture != nil || imageGesture != nil || pinGesture != nil
    }
}
