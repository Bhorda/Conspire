//
//  SpaceModels.swift
//  Conspire
//

import Foundation
import SwiftData

/// The level above a board.
///
/// A space is what gives "shared" a boundary: its boards can draw on the same
/// resources, and a resource belongs to exactly one space. Boards reference it
/// by a plain `projectID` rather than a SwiftData relationship, matching how
/// fields, links and images are already scoped to a board.
///
/// **Still called `ProjectEntity`, and its boards still carry a `projectID`.**
/// Spaces were called projects, and SwiftData takes the entity's name and its
/// property names from this declaration — renaming either is a schema change
/// that needs a migration plan to carry the existing rows across. The only copy
/// of anybody's boards is the one on their own disk, so the names in the store
/// stay as they are and the rest of the app speaks of spaces. The persistence
/// layer is the one place allowed to use the old words.
@Model
final class ProjectEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var lastOpenedAt: Date

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
        self.createdAt = .now
        self.updatedAt = .now
        self.lastOpenedAt = .now
    }
}

struct SpaceSummary: Identifiable, Equatable {
    let id: UUID
    let name: String
    let lastOpenedAt: Date
    let boardCount: Int
}
