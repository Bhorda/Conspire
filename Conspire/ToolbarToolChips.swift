//
//  ToolbarToolChips.swift
//  Conspire
//

import SwiftUI

/// The tool chips along the bottom toolbar.
///
/// Fill is the only indicator. Exactly one symbol in the whole row is filled —
/// the tool that is up, drawn in the colour it will use — and everything else
/// is an outline at full strength. So an inactive tool shows no filled swatch
/// at all, even though it remembers which colour it would use; that belongs to
/// the moment you pick it up, not to the resting row.
///
/// Nothing here animates. These symbols change state in bursts (every creation
/// hands the tool back on its own), and a transition on each one reads as
/// flicker rather than feedback.

/// Outline and filled forms of one tool's symbol. Several of these are not
/// `.fill` variants of each other (`circle.dashed.fill` does not exist), so
/// the pair is named explicitly rather than derived with `.symbolVariant`.
struct ToolSymbolPair {
    let outline: String
    let filled: String

    static let hand = ToolSymbolPair(outline: "hand.raised", filled: "hand.raised.fill")
    /// The hand with something in it. Picking notes up is the one thing the
    /// hand does that has no other sign in the chrome — the pile follows the
    /// pointer, so if you look away from it there is nothing to say you are
    /// still holding anything.
    static let handCarrying = ToolSymbolPair(
        outline: "rectangle.and.hand.point.up.left",
        filled: "rectangle.and.hand.point.up.left.fill"
    )
    static let note = ToolSymbolPair(outline: "square", filled: "square.inset.filled")
    static let string = ToolSymbolPair(
        outline: "point.bottomleft.forward.to.point.topright.scurvepath",
        filled: "point.bottomleft.forward.to.point.topright.scurvepath.fill"
    )
    static let field = ToolSymbolPair(outline: "circle.dashed", filled: "circle.dashed.inset.filled")

    func name(filled: Bool) -> String { filled ? self.filled : outline }
}

/// The tool in hand, riding along just below and right of the pointer.
///
/// The toolbar already says which tool is up, but while you are working your
/// eyes are on the board and not on the toolbar — and the tools hand
/// themselves back after one use, so which one is up changes under you. Only
/// the tools that make something get a badge: the hand is the resting state,
/// and a mark beside the pointer at all times is noise rather than news.
///
/// Drawn in the canvas layer, below the chrome, so it passes behind the glass
/// panels rather than floating over them.
struct CursorToolBadgeView: View {
    @ObservedObject var store: WhiteboardStore
    let viewportSize: CGSize

    /// Below and right of the pointer's own hot spot, clear of the arrow.
    private let offset = CGSize(width: 13, height: 15)
    private let box: CGFloat = 16

    private var badge: (symbol: String, colour: Color)? {
        switch store.placementMode {
        case .hand:
            return nil
        case .note:
            return (ToolSymbolPair.note.filled, colour(WhiteboardStyle.noteBackgrounds, store.noteColourPicked))
        case .string:
            return (ToolSymbolPair.string.filled, colour(WhiteboardStyle.stringColors, store.stringColourPicked))
        case .field:
            return (ToolSymbolPair.field.filled, colour(WhiteboardStyle.fieldEdges, store.fieldColourPicked))
        }
    }

    private func colour(_ palette: [Color], _ index: Int) -> Color {
        palette.indices.contains(index) ? palette[index] : .primary
    }

    var body: some View {
        // Not while typing: the pointer is nowhere near the work, and the badge
        // would sit over the words.
        if let badge, store.editingNoteID == nil {
            Image(systemName: badge.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(badge.colour)
                // The colours are the tool's own, and some of them are pale
                // against a pale note, so the badge carries its own edge.
                .shadow(color: .black.opacity(0.5), radius: 1.5, y: 0.5)
                .frame(width: box, height: box)
                .position(
                    x: min(max(store.cursorInRoot.x + offset.width, box / 2), viewportSize.width - box / 2),
                    y: min(max(store.cursorInRoot.y + offset.height, box / 2), viewportSize.height - box / 2)
                )
                .allowsHitTesting(false)
        }
    }
}

/// Shared chip metrics, so the hand and the swatch rows are the same pill.
private struct ToolChipContainer: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .frame(height: WhiteboardStyle.toolbarChipHeight)
            // A glass button otherwise only answers on its symbol, so the
            // whole pill has to be claimed as the hit area.
            .contentShape(.capsule)
            .chromeChip(in: .capsule)
    }
}

/// The hand: the resting state, so it leads the row and carries no colour.
struct HandToolChip: View {
    let isActive: Bool
    let isCarrying: Bool
    let activate: () -> Void

    private var symbols: ToolSymbolPair {
        isCarrying ? .handCarrying : .hand
    }

    var body: some View {
        Button(action: activate) {
            Image(systemName: symbols.name(filled: isActive))
                .font(.system(size: WhiteboardStyle.toolbarSymbolSize, weight: .semibold))
                .foregroundStyle(Color.primary)
                // A fixed box: the two hands are different symbols, so without
                // it the chip changed width whenever you picked notes up.
                .frame(
                    width: WhiteboardStyle.toolbarSymbolBox.width,
                    height: WhiteboardStyle.toolbarSymbolBox.height
                )
                .padding(.horizontal, 14)
                .frame(height: WhiteboardStyle.toolbarChipHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(.capsule)
        .chromeChip(in: .capsule)
        .help(
            isCarrying
                ? "Holding notes — click to put them down, Esc to drop them here"
                : "Hand — move and adjust anything, create nothing (Esc)"
        )
    }
}

/// One tool's colour swatches in a single chip.
struct ToolSwatchRow: View {
    let symbols: ToolSymbolPair
    let colours: [Color]
    let picked: Int
    let isActive: Bool
    let help: String
    let pick: (Int) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(colours.indices, id: \.self) { index in
                Button {
                    pick(index)
                } label: {
                    Image(systemName: symbols.name(filled: isActive && picked == index))
                        .font(.system(size: WhiteboardStyle.toolbarSymbolSize, weight: .semibold))
                        .foregroundStyle(colours[index])
                }
                .buttonStyle(.plain)
            }
        }
        .modifier(ToolChipContainer())
        .help(help)
    }
}
