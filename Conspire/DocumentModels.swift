//
//  DocumentModels.swift
//  Conspire
//

import Foundation
import SwiftData

/// A piece of imported text belonging to a space — a transcript, usually.
///
/// **Its text never changes.** What is imported is what is read, for as long
/// as the document exists; re-importing makes a new document rather than
/// rewriting this one. That is the whole reason an excerpt can be a pair of
/// offsets instead of an anchor that has to be repaired every time a character
/// moves, and it is worth defending: a stored range into editable text is a
/// quote that quietly starts saying something its speaker did not.
///
/// Scoped by a plain `spaceID`, like boards and the library, rather than by a
/// SwiftData relationship.
@Model
final class DocumentEntity {
    @Attribute(.unique) var id: UUID
    var spaceID: UUID
    var name: String
    /// Plain, unparsed, exactly as imported — speakers and timestamps are
    /// still just lines of text. Anything read out of them later is derived at
    /// load, and because this never changes, deriving it later cannot
    /// invalidate a single excerpt already taken.
    ///
    /// Not `.externalStorage`: that option is for `Data`, and an hour of
    /// transcript is tens of kilobytes, which SQLite holds without complaint.
    var text: String
    var importedAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        spaceID: UUID,
        name: String,
        text: String,
        importedAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.spaceID = spaceID
        self.name = name
        self.text = text
        self.importedAt = importedAt
        self.updatedAt = updatedAt
    }
}

/// One span of a document, marked with one text resource.
///
/// A row per application, not per span: two codes on the same words are two
/// excerpts over identical ranges, which is what an inductive first pass does
/// constantly and what most tools make hard. One to many, and nothing here
/// knows or cares whether the ranges of two excerpts overlap.
///
/// `textResourceID` is the code, though neither this model nor the store says
/// "code" anywhere — a text resource is reusable words, and whether a given
/// one is a code in somebody's codebook or a label on a sticky note is their
/// business, not the schema's.
@Model
final class ExcerptEntity {
    @Attribute(.unique) var id: UUID
    var documentID: UUID
    /// The `TextResourceEntity` this span is marked with.
    var textResourceID: UUID
    /// UTF-16 offsets, which is the space `NSRange` counts in, so the text
    /// view can hand its selection over without converting anything.
    var start: Int
    var length: Int
    /// The words at that range, copied at the moment the excerpt was made.
    ///
    /// Redundant while the document is open, and the point of it is every
    /// other moment: the codebook can list what a code actually covers without
    /// loading documents, an export needs no document at all, and an excerpt
    /// whose offsets ever stop making sense is still readable rather than a
    /// dangling pair of integers.
    var quotedText: String
    /// Why this span, in the coder's own words. How a reflexive pass records a
    /// decision it may want to argue with later.
    var memo: String?
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        documentID: UUID,
        textResourceID: UUID,
        start: Int,
        length: Int,
        quotedText: String,
        memo: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.documentID = documentID
        self.textResourceID = textResourceID
        self.start = start
        self.length = length
        self.quotedText = quotedText
        self.memo = memo
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The range this excerpt covers, for the text view to highlight.
    var range: NSRange { NSRange(location: start, length: length) }
}

// MARK: - Values

/// A document without its text. A sidebar list has no business holding an
/// hour of transcript per row.
struct DocumentSummary: Identifiable, Equatable {
    let id: UUID
    var name: String
    var importedAt: Date
    var characterCount: Int
}

struct Excerpt: Identifiable, Equatable {
    let id: UUID
    let documentID: UUID
    var textResourceID: UUID
    var start: Int
    var length: Int
    var quotedText: String
    var memo: String?
    var createdAt: Date

    var range: NSRange { NSRange(location: start, length: length) }
}

/// A text resource seen as a code: its words, its colour, and how much of the
/// study it covers.
///
/// A view type, not a stored one. Nothing is promoted to being a code by
/// appearing here — this is just what the coding bar and the gutter need to
/// know about a resource while they are being drawn.
struct CodeEntry: Identifiable, Equatable {
    let id: UUID
    var text: String
    var colourIndex: Int
    var excerptCount: Int
    /// The code this one sits under, if any.
    var parentID: UUID?
}

/// One excerpt, seen from the codebook: which document, and what it says.
///
/// The sibling of `ResourceUse`, which answers the same question for a picture
/// on a board. Carries the quoted words so a list of them can be read without
/// opening anything.
struct QuoteUse: Identifiable, Equatable {
    let id: UUID
    let documentID: UUID
    let documentName: String
    let quotedText: String
    let start: Int
    let length: Int
    var isInOpenDocument: Bool

    var range: NSRange { NSRange(location: start, length: length) }
}

/// A code with whatever sits under it.
struct CodeNode: Identifiable, Equatable {
    let code: CodeEntry
    let children: [CodeNode]
    /// Excerpts on this code and on everything under it. A theme's own count
    /// is usually nil — the quotes are on the codes beneath it — so the
    /// rolled-up number is the one that answers "how much of the study is
    /// this".
    let totalExcerptCount: Int

    var id: UUID { code.id }
}

/// Codes under codes.
///
/// Parents are plain ids, like every other link in this store, so nothing in
/// the schema prevents a loop. Both of these are written to survive one: a
/// chain that comes back on itself is treated as no parent at all rather than
/// hanging the sidebar, and `wouldCycle` is the guard that stops one being
/// made in the first place.
enum CodeHierarchy {
    static func tree(of codes: [CodeEntry]) -> [CodeNode] {
        let byID = Dictionary(codes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        /// The parent to actually use: nil for a top-level code, one that
        /// points at itself, one whose parent has been deleted, or one caught
        /// in a loop.
        func parent(of code: CodeEntry) -> UUID? {
            guard let parent = code.parentID, parent != code.id, byID[parent] != nil
            else { return nil }
            var seen: Set<UUID> = [code.id]
            var cursor: UUID? = parent
            while let id = cursor {
                if seen.contains(id) { return nil }
                seen.insert(id)
                cursor = byID[id]?.parentID
            }
            return parent
        }

        var children: [UUID: [CodeEntry]] = [:]
        var roots: [CodeEntry] = []
        for code in codes {
            if let parent = parent(of: code) {
                children[parent, default: []].append(code)
            } else {
                roots.append(code)
            }
        }

        func node(_ code: CodeEntry) -> CodeNode {
            let below = (children[code.id] ?? []).map(node)
            return CodeNode(
                code: code,
                children: below,
                totalExcerptCount: code.excerptCount
                    + below.reduce(0) { $0 + $1.totalExcerptCount }
            )
        }
        return roots.map(node)
    }

    /// Whether putting `child` under `parent` would make a loop — because they
    /// are the same code, or because the child is already somewhere above the
    /// parent.
    static func wouldCycle(moving child: UUID, under parent: UUID, in codes: [CodeEntry]) -> Bool {
        if child == parent { return true }
        let byID = Dictionary(codes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<UUID> = []
        var cursor: UUID? = parent
        while let id = cursor {
            if id == child { return true }
            if seen.contains(id) { return false }
            seen.insert(id)
            cursor = byID[id]?.parentID
        }
        return false
    }
}

enum CodeColour {
    /// A resource's own colour if it has been given one, and otherwise one
    /// derived from its id so the same code is the same colour every time.
    static func index(for resource: TextResource) -> Int {
        resource.colour ?? stable(resource.id)
    }

    /// Deliberately not `hashValue`: Swift seeds hashing per process, so a
    /// colour taken from it would be a different colour after every launch.
    /// The bytes of the id do not move.
    static func stable(_ id: UUID) -> Int {
        var accumulated = 0
        withUnsafeBytes(of: id.uuid) { bytes in
            for byte in bytes { accumulated = (accumulated &* 31 &+ Int(byte)) & 0xFFFF }
        }
        return accumulated
    }
}

extension ExcerptEntity {
    func toExcerpt() -> Excerpt {
        Excerpt(
            id: id,
            documentID: documentID,
            textResourceID: textResourceID,
            start: start,
            length: length,
            quotedText: quotedText,
            memo: memo,
            createdAt: createdAt
        )
    }
}

extension DocumentEntity {
    func toSummary() -> DocumentSummary {
        DocumentSummary(
            id: id,
            name: name,
            importedAt: importedAt,
            characterCount: text.utf16.count
        )
    }
}
