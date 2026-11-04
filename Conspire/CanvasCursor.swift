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
            return .image(CursorImage.crosshair, hotSpot: .center)
        case .resizeCorner:
            return .frameResize(position: .bottomTrailing)
        }
    }
}

/// The two cursor images we draw ourselves.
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
enum CursorImage {
    /// Margin round the drawing, so the dark edge is not clipped. The hot spot
    /// is derived from it rather than guessed.
    private static let pad: CGFloat = 2

    /// A crosshair with a gap at the middle, so the point being aimed at is not
    /// under ink. An odd number of points across, so there is a true centre.
    static let crosshair: Image = {
        let side: CGFloat = 23
        let image = NSImage(size: CGSize(width: side, height: side), flipped: false) { _ in
            let mid = side / 2
            let arm: CGFloat = 9
            let gap: CGFloat = 2.5
            let path = NSBezierPath()
            for (from, to) in [
                (CGPoint(x: mid - arm, y: mid), CGPoint(x: mid - gap, y: mid)),
                (CGPoint(x: mid + gap, y: mid), CGPoint(x: mid + arm, y: mid)),
                (CGPoint(x: mid, y: mid - arm), CGPoint(x: mid, y: mid - gap)),
                (CGPoint(x: mid, y: mid + gap), CGPoint(x: mid, y: mid + arm)),
            ] {
                path.move(to: from)
                path.line(to: to)
            }
            // The dark edge first, then the white on top of it.
            NSColor.black.withAlphaComponent(0.75).setStroke()
            path.lineWidth = 3.5
            path.stroke()
            NSColor.white.setStroke()
            path.lineWidth = 1.5
            path.stroke()
            return true
        }
        return Image(nsImage: image)
    }()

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
