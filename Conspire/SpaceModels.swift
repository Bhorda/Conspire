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
/// by a plain `spaceID` rather than a SwiftData relationship, matching how
/// fields, links and images are already scoped to a board.
///
/// This was `ProjectEntity`, and the store on anybody's disk still has a table
/// by that name until `ConspireMigrationPlan` copies it across — see
/// `SchemaMigration.swift` for why that one cannot be a rename.
@Model
final class SpaceEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    var lastOpenedAt: Date

    /// The dates are parameters so the migration can carry a space's own
    /// history across rather than stamping everything as new.
    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = .now,
        updatedAt: Date = .now,
        lastOpenedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastOpenedAt = lastOpenedAt
    }
}

struct SpaceSummary: Identifiable, Equatable {
    let id: UUID
    let name: String
    let lastOpenedAt: Date
    let boardCount: Int
}
