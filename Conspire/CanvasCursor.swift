//
//  CanvasCursor.swift
//  Conspire
//

import AppKit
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
            return .image(CursorImage.pencil, hotSpot: CursorImage.pencilTip)
        case .crosshair:
            // macOS's own crosshair, which `rectSelection` is on this platform.
            // Drawing one by hand was both less familiar and, being a custom
            // image, deaf to the pointer settings in Accessibility.
            return .rectSelection
        case .resizeCorner:
            return .frameResize(position: .bottomTrailing)
        }
    }
}

/// The one cursor image we draw ourselves.
///
/// Drawn into a bitmap of known size rather than handed to `PointerStyle` as a
/// bare `Image(systemName:)`. A bare symbol has no font environment for a
/// pointer style to size it against, so what it renders at — or whether it
/// renders at all — is not ours to decide. Drawing it means the size, the
/// colour and, most of all, the hot spot are where this file says they are
/// instead of somewhere inside a glyph's own padding.
///
/// White with a dark edge, like every macOS pointer, because the canvas can
/// have anything behind it: a pale note, a dark photograph, bare board.
///
/// Only the pencil. Everything else has a system style, which looks native and
/// honours the pointer settings in Accessibility — including the crosshair,
/// which is `PointerStyle.rectSelection` on macOS.
enum CursorImage {
    /// Margin round the drawing, so the dark edge is not clipped. The hot spot
    /// is derived from it rather than guessed.
    private static let pad: CGFloat = 2

    static let pencil: Image = symbol("pencil", pointSize: 17)

    /// The pencil's point, which is at the bottom left of the glyph — inset by
    /// the margin the drawing added, which is why this is computed rather than
    /// just `.bottomLeading`.
    static let pencilTip: UnitPoint = {
        let side = symbolSide(pointSize: 17)
        return UnitPoint(x: pad / side, y: 1 - pad / side)
    }()

    private static func symbolSide(pointSize: CGFloat) -> CGFloat {
        pointSize + pad * 2
    }

    private static func symbol(_ name: String, pointSize: CGFloat) -> Image {
        let side = symbolSide(pointSize: pointSize)
        // Coloured by the configuration, not by the fill colour at draw time:
        // a template image is tinted by whatever is drawing it, which inside an
        // `NSImage` drawing handler is nothing in particular.
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        guard let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else {
            return Image(systemName: name)
        }
        glyph.isTemplate = false

        let canvas = NSImage(size: CGSize(width: side, height: side), flipped: false) { _ in
            let origin = CGPoint(
                x: (side - glyph.size.width) / 2,
                y: (side - glyph.size.height) / 2
            )
            let rect = CGRect(origin: origin, size: glyph.size)
            // The dark edge is a shadow in every direction rather than an
            // outline, which a template image cannot give us.
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.8)
            shadow.shadowBlurRadius = 1.6
            shadow.shadowOffset = .zero
            NSGraphicsContext.current?.saveGraphicsState()
            shadow.set()
            glyph.draw(in: rect)
            NSGraphicsContext.current?.restoreGraphicsState()
            return true
        }
        return Image(nsImage: canvas)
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
        case .pencil: return true
        case .arrow, .grab, .grabbing, .crosshair, .resizeCorner: return false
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
