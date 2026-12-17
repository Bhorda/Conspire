//
//  ReaderTypography.swift
//  Conspire
//

import AppKit

/// How a transcript is set.
///
/// Its own type because reading is the work here. A coding pass is hours of
/// close reading, and the size, the leading and the face are the difference
/// between finishing it and giving up — which is personal enough that the only
/// sensible thing is to hand it over.
struct ReaderTypography: Equatable {
    var face: ReaderTypeface = .system
    var size: CGFloat = 14
    /// A multiple of the line height, not a point value, so it keeps its
    /// proportions when the size changes.
    var lineSpacing: CGFloat = 1.35
    /// Points added between characters. Small numbers: a tenth of a point is
    /// visible across a paragraph.
    var letterSpacing: CGFloat = 0

    /// How many characters should fit on a line. The measure, in other words
    /// — set in characters rather than in points because that is the thing
    /// that governs whether the eye finds the next line, and it has to hold
    /// when the type size changes.
    var charactersPerLine: CGFloat = 78

    static let sizeRange: ClosedRange<CGFloat> = 11...24
    static let measureRange: ClosedRange<CGFloat> = 40...120
    static let lineSpacingRange: ClosedRange<CGFloat> = 1.0...2.2
    static let letterSpacingRange: ClosedRange<CGFloat> = -0.4...2.0

    var font: NSFont { face.font(ofSize: size) }

    /// A stretch of ordinary lowercase text, for measuring an average advance.
    /// Not "x" or "0": in a proportional face the letters differ enough that
    /// one of them is no guide to a line of them.
    private static let sample = "abcdefghijklmnopqrstuvwxyz abcdefghijklmnopqrstuvwxyz "

    /// What one character costs, on average, as this is set.
    func averageCharacterWidth() -> CGFloat {
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if letterSpacing != 0 { attributes[.kern] = letterSpacing }
        let width = (Self.sample as NSString).size(withAttributes: attributes).width
        return max(width / CGFloat(Self.sample.count), 1)
    }

    /// The column width that holds about `charactersPerLine` characters.
    func columnWidth() -> CGFloat {
        max(280, (averageCharacterWidth() * charactersPerLine).rounded())
    }

    /// The attributes a transcript is drawn with.
    func attributes() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = lineSpacing
        // Kept proportional to the leading: a paragraph gap that stays at 8
        // points while the lines open up stops reading as a gap at all.
        paragraph.paragraphSpacing = size * 0.55

        var attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        // Zero is not the same as absent for kerning: setting it switches off
        // the font's own pair kerning, which is not what "no extra tracking"
        // should mean.
        if letterSpacing != 0 { attributes[.kern] = letterSpacing }
        return attributes
    }

    /// Everything that changes how the text is laid out, for deciding whether
    /// a redraw is needed.
    var identity: String {
        "\(face.rawValue)|\(size)|\(lineSpacing)|\(letterSpacing)|\(charactersPerLine)"
    }
}

/// The faces on offer.
///
/// Three come from the system and are always there; the fourth is only listed
/// when it is installed, because a menu entry that silently gives you
/// something else is worse than one that is not there.
enum ReaderTypeface: String, CaseIterable, Identifiable {
    case system
    case serif
    case mono
    case hyperlegible

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .serif: return "New York"
        case .mono: return "SF Mono"
        case .hyperlegible: return "Atkinson Hyperlegible"
        }
    }

    var note: String {
        switch self {
        case .system: return "San Francisco, the default"
        case .serif: return "Apple's serif, for long reading"
        case .mono: return "Fixed width"
        case .hyperlegible: return "Drawn for low vision"
        }
    }

    /// The names this face might be installed under. Empty for the ones the
    /// system draws from a descriptor rather than a family name.
    private var installedNames: [String] {
        switch self {
        case .hyperlegible:
            return [
                "Atkinson Hyperlegible", "AtkinsonHyperlegible-Regular",
                "Atkinson Hyperlegible Next", "AtkinsonHyperlegibleNext-Regular",
            ]
        default:
            return []
        }
    }

    var isAvailable: Bool {
        guard !installedNames.isEmpty else { return true }
        return installedNames.contains { NSFont(name: $0, size: 12) != nil }
    }

    /// The faces worth showing: the system's, plus any extra actually present.
    static var available: [ReaderTypeface] { allCases.filter(\.isAvailable) }

    func font(ofSize size: CGFloat) -> NSFont {
        switch self {
        case .system:
            return .systemFont(ofSize: size)
        case .mono:
            return .monospacedSystemFont(ofSize: size, weight: .regular)
        case .serif:
            // New York, reached through the design rather than by name — the
            // name is not a thing you can rely on across releases.
            let base = NSFont.systemFont(ofSize: size)
            guard let descriptor = base.fontDescriptor.withDesign(.serif),
                  let serif = NSFont(descriptor: descriptor, size: size)
            else { return base }
            return serif
        case .hyperlegible:
            for name in installedNames {
                if let font = NSFont(name: name, size: size) { return font }
            }
            return .systemFont(ofSize: size)
        }
    }
}

/// How the reader marks the page, as opposed to how it sets the type.
///
/// Neutral rather than tinted. The accent colour was doing three jobs here —
/// the line you are on, the cursor, and the selection — and on a page of
/// coloured code highlights a fourth colour competing with them is noise. A
/// translucent white says "this is where you are" without claiming to mean
/// anything, which leaves colour free to mean something.
enum ReaderMarks {
    /// White on a dark page, black on a light one, at the given strength.
    ///
    /// Dynamic rather than literally `NSColor.white`: translucent white over a
    /// light background is invisible, and a reader who works in daylight
    /// should not lose their cursor for it.
    static func ink(_ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return (dark ? NSColor.white : NSColor.black).withAlphaComponent(alpha)
        }
    }

    // The marks share one neutral white with the excerpt tint, so what
    // separates them is strength, and the order has to hold:
    //
    //     line anchor  <  excerpt tint (0.10 rising to 0.30)  <  selection  <  cursor
    //
    // The anchor sits under the faintest coded span so it never looks like
    // coding, and the selection sits above the densest pile of codes so it
    // never looks like one either. `marksStayLegible` holds this.

    /// The line the cursor is on. Faint enough to sit under a coded highlight
    /// without muddying it.
    static let lineAnchorAlpha: CGFloat = 0.05

    /// A selection — and the cursor once the spacebar has armed one, because
    /// the cursor at that moment *is* a selection, of a single character.
    static let selectionAlpha: CGFloat = 0.34

    /// The cursor at rest. The smallest mark on the page, so the strongest.
    static let cursorAlpha: CGFloat = 0.46

    /// How tall a character is: the ascender above the baseline and the
    /// descender below it, and nothing else.
    ///
    /// Deliberately not the height of the line box. The box carries the line
    /// spacing, so a mark drawn to it grows every time the reader opens the
    /// lines out — which is how the block cursor came to stand a good deal
    /// taller than the letters it was standing on.
    static func characterHeight(of font: NSFont) -> CGFloat {
        max(font.ascender - font.descender, 1)
    }

    /// The band the letters occupy on a line whose baseline falls at `baseline`.
    static func characterBand(
        x: CGFloat, width: CGFloat, baseline: CGFloat, font: NSFont
    ) -> NSRect {
        NSRect(
            x: x,
            y: baseline - font.ascender,
            width: width,
            height: characterHeight(of: font)
        )
    }

    static var lineAnchor: NSColor { ink(lineAnchorAlpha) }
    static var selection: NSColor { ink(selectionAlpha) }
    static var cursor: NSColor { ink(cursorAlpha) }
}
