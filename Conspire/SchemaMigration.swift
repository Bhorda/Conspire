//
//  SchemaMigration.swift
//  Conspire
//

import Foundation
import SwiftData

/// The store's shape, version by version, and how to get from one to the next.
///
/// Version 1 is everything as it shipped: a `ProjectEntity`, and boards and
/// resources carrying a `projectID`. Version 2 renames it to `SpaceEntity` with
/// a `spaceID`, which SwiftData cannot do on its own — a property rename is
/// lightweight if you tell it the old column name, but an *entity* rename is
/// not, because there is no `originalName` for a model. So the rows are read
/// out under the old name and written back under the new one by hand.
///
/// Only the four models whose shape changed need a copy of their old selves.
/// Links, fields, image placements and pins are scoped by a plain `boardID` and
/// never mentioned a space, so both versions list the same types for those.
///
/// Notes and groups are copied even though nothing about them changed, because
/// their relationship to a board is typed: `BoardEntity.notes` has to mean
/// *this* version's `NoteEntity`.
///
/// Version 3 adds documents and the excerpts taken from them, a definition on
/// a text resource and an excerpt id on a note. All new tables and new
/// nullable columns, so that stage is lightweight — the cost was in version 2,
/// which had to stop being the live models and freeze copies of the four it
/// shares with version 3. That is the price of every version from here, and it
/// is cheapest paid while the only rows in anybody's store are ones they can
/// afford to lose.

// MARK: - Version 1: projects

enum SpaceSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            ProjectEntity.self,
            BoardEntity.self, NoteEntity.self, NoteGroupEntity.self,
            ImageResourceEntity.self, TextResourceEntity.self,
            LinkEntity.self, FieldEntity.self, ImageEntity.self, ImagePinEntity.self,
        ]
    }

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

    @Model
    final class BoardEntity {
        @Attribute(.unique) var id: UUID
        var name: String
        var createdAt: Date
        var updatedAt: Date
        var lastOpenedAt: Date
        var canvasPanX: Double
        var canvasPanY: Double
        var canvasScale: Double
        var projectID: UUID?
        @Relationship(deleteRule: .cascade, inverse: \NoteEntity.board) var notes: [NoteEntity]
        @Relationship(deleteRule: .cascade, inverse: \NoteGroupEntity.board)
        var groups: [NoteGroupEntity]

        init(id: UUID = UUID(), name: String, projectID: UUID? = nil) {
            self.id = id
            self.name = name
            self.projectID = projectID
            self.createdAt = .now
            self.updatedAt = .now
            self.lastOpenedAt = .now
            self.canvasPanX = 0
            self.canvasPanY = 0
            self.canvasScale = 1
            self.notes = []
            self.groups = []
        }
    }

    @Model
    final class NoteEntity {
        @Attribute(.unique) var id: UUID
        var text: String
        var colour: Int
        var textResourceID: UUID?
        var stamp: String?
        var board: BoardEntity?

        init(
            id: UUID = UUID(),
            text: String = "",
            colour: Int = 0,
            textResourceID: UUID? = nil,
            stamp: String? = nil,
            board: BoardEntity? = nil
        ) {
            self.id = id
            self.text = text
            self.colour = colour
            self.textResourceID = textResourceID
            self.stamp = stamp
            self.board = board
        }
    }

    @Model
    final class NoteGroupEntity {
        @Attribute(.unique) var id: UUID
        var anchorX: Double
        var anchorY: Double
        var zOrder: Int
        var noteIDsBlob: Data
        var board: BoardEntity?

        init(
            id: UUID = UUID(),
            anchorX: Double,
            anchorY: Double,
            zOrder: Int,
            noteIDsBlob: Data,
            board: BoardEntity? = nil
        ) {
            self.id = id
            self.anchorX = anchorX
            self.anchorY = anchorY
            self.zOrder = zOrder
            self.noteIDsBlob = noteIDsBlob
            self.board = board
        }
    }

    @Model
    final class ImageResourceEntity {
        @Attribute(.unique) var id: UUID
        var projectID: UUID
        var name: String
        @Attribute(.externalStorage) var originalData: Data
        @Attribute(.externalStorage) var displayData: Data
        @Attribute(.externalStorage) var thumbnailData: Data
        var nativeWidth: Double
        var nativeHeight: Double
        var displayPixelCap: Int
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            projectID: UUID,
            name: String,
            originalData: Data,
            displayData: Data,
            thumbnailData: Data,
            nativeWidth: Double,
            nativeHeight: Double,
            displayPixelCap: Int,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.projectID = projectID
            self.name = name
            self.originalData = originalData
            self.displayData = displayData
            self.thumbnailData = thumbnailData
            self.nativeWidth = nativeWidth
            self.nativeHeight = nativeHeight
            self.displayPixelCap = displayPixelCap
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }

    @Model
    final class TextResourceEntity {
        @Attribute(.unique) var id: UUID
        var projectID: UUID
        var text: String
        var category: String?
        var colour: Int?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            projectID: UUID,
            text: String,
            category: String? = nil,
            colour: Int? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.projectID = projectID
            self.text = text
            self.category = category
            self.colour = colour
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

// MARK: - Version 2: spaces

enum SpaceSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    /// Version 2 used to be the live models, because it was the latest. It is
    /// not any more, so the two models version 3 adds columns to have to be
    /// frozen here as they were — and a board and a group come with them, for
    /// the same reason they did in version 1: `BoardEntity.notes` is typed,
    /// and it has to mean *this* version's note.
    ///
    /// Spaces, image resources, links, fields, image placements and pins are
    /// untouched by version 3 and so are still described by the live models.
    static var models: [any PersistentModel.Type] {
        [
            SpaceEntity.self,
            BoardEntity.self, NoteEntity.self, NoteGroupEntity.self,
            ImageResourceEntity.self, TextResourceEntity.self,
            LinkEntity.self, FieldEntity.self, ImageEntity.self, ImagePinEntity.self,
        ]
    }

    @Model
    final class BoardEntity {
        @Attribute(.unique) var id: UUID
        var name: String
        var createdAt: Date
        var updatedAt: Date
        var lastOpenedAt: Date
        var canvasPanX: Double
        var canvasPanY: Double
        var canvasScale: Double
        @Attribute(originalName: "projectID") var spaceID: UUID?
        @Relationship(deleteRule: .cascade, inverse: \NoteEntity.board) var notes: [NoteEntity]
        @Relationship(deleteRule: .cascade, inverse: \NoteGroupEntity.board)
        var groups: [NoteGroupEntity]

        init(id: UUID = UUID(), name: String, spaceID: UUID? = nil) {
            self.id = id
            self.name = name
            self.spaceID = spaceID
            self.createdAt = .now
            self.updatedAt = .now
            self.lastOpenedAt = .now
            self.canvasPanX = 0
            self.canvasPanY = 0
            self.canvasScale = 1
            self.notes = []
            self.groups = []
        }
    }

    @Model
    final class NoteEntity {
        @Attribute(.unique) var id: UUID
        var text: String
        var colour: Int
        var textResourceID: UUID?
        var stamp: String?
        var board: BoardEntity?

        init(
            id: UUID = UUID(),
            text: String = "",
            colour: Int = 0,
            textResourceID: UUID? = nil,
            stamp: String? = nil,
            board: BoardEntity? = nil
        ) {
            self.id = id
            self.text = text
            self.colour = colour
            self.textResourceID = textResourceID
            self.stamp = stamp
            self.board = board
        }
    }

    @Model
    final class NoteGroupEntity {
        @Attribute(.unique) var id: UUID
        var anchorX: Double
        var anchorY: Double
        var zOrder: Int
        var noteIDsBlob: Data
        var board: BoardEntity?

        init(
            id: UUID = UUID(),
            anchorX: Double,
            anchorY: Double,
            zOrder: Int,
            noteIDsBlob: Data,
            board: BoardEntity? = nil
        ) {
            self.id = id
            self.anchorX = anchorX
            self.anchorY = anchorY
            self.zOrder = zOrder
            self.noteIDsBlob = noteIDsBlob
            self.board = board
        }
    }

    @Model
    final class TextResourceEntity {
        @Attribute(.unique) var id: UUID
        @Attribute(originalName: "projectID") var spaceID: UUID
        var text: String
        var category: String?
        var colour: Int?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            spaceID: UUID,
            text: String,
            category: String? = nil,
            colour: Int? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.spaceID = spaceID
            self.text = text
            self.category = category
            self.colour = colour
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

// MARK: - Version 3: documents

/// Documents and the excerpts taken from them, and the two columns that hang
/// the rest of it together: a definition on a text resource, and an excerpt id
/// on a note so a quote can stand on a board and still know where it came
/// from.
///
/// Every one of those is a new table or a new nullable column, which is the
/// definition of a lightweight migration — SwiftData works it out from the two
/// descriptions and there is nothing to carry across by hand.
enum SpaceSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    /// Version 3 used to be the live models. Version 4 adds a column to a text
    /// resource, so this version's copy of one is frozen here as it was.
    /// Everything else version 4 leaves alone, and so is still described by
    /// the live models.
    static var models: [any PersistentModel.Type] {
        [
            SpaceEntity.self,
            BoardEntity.self, NoteEntity.self, NoteGroupEntity.self,
            ImageResourceEntity.self, TextResourceEntity.self,
            DocumentEntity.self, ExcerptEntity.self,
            LinkEntity.self, FieldEntity.self, ImageEntity.self, ImagePinEntity.self,
        ]
    }

    @Model
    final class TextResourceEntity {
        @Attribute(.unique) var id: UUID
        @Attribute(originalName: "projectID") var spaceID: UUID
        var text: String
        var category: String?
        var colour: Int?
        var definition: String?
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            spaceID: UUID,
            text: String,
            category: String? = nil,
            colour: Int? = nil,
            definition: String? = nil,
            createdAt: Date = .now,
            updatedAt: Date = .now
        ) {
            self.id = id
            self.spaceID = spaceID
            self.text = text
            self.category = category
            self.colour = colour
            self.definition = definition
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

// MARK: - Version 4: codes under codes

/// One nullable column: the resource a resource sits under, so a codebook can
/// be a hierarchy instead of a list. Lightweight, like version 3 — SwiftData
/// reads the two descriptions and works out that a column appeared.
enum SpaceSchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }

    /// The live models, which is the point of a latest version: new work is
    /// done on these and nothing has to be copied to describe them.
    static var models: [any PersistentModel.Type] {
        [
            SpaceEntity.self,
            BoardEntity.self, NoteEntity.self, NoteGroupEntity.self,
            ImageResourceEntity.self, TextResourceEntity.self,
            DocumentEntity.self, ExcerptEntity.self,
            LinkEntity.self, FieldEntity.self, ImageEntity.self, ImagePinEntity.self,
        ]
    }
}

// MARK: - The plan

enum ConspireMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [SpaceSchemaV1.self, SpaceSchemaV2.self, SpaceSchemaV3.self, SpaceSchemaV4.self]
    }

    static var stages: [MigrationStage] {
        [projectsBecomeSpaces, documentsArrive, codesNest]
    }

    /// Reads every project out from under the old name, then writes each one
    /// back as a space with the **same id** — which is what makes the boards
    /// and resources pointing at it still point at it. Their own columns are
    /// renamed by `@Attribute(originalName:)` on the new models, which is
    /// lightweight and needs nothing here.
    ///
    /// Custom rather than lightweight because an entity rename has no
    /// `originalName` to declare. `willMigrate` sees the old schema and
    /// `didMigrate` the new one, with no context in common, so the rows travel
    /// between them as plain values.
    static let projectsBecomeSpaces = MigrationStage.custom(
        fromVersion: SpaceSchemaV1.self,
        toVersion: SpaceSchemaV2.self,
        willMigrate: { context in
            let projects = try context.fetch(
                FetchDescriptor<SpaceSchemaV1.ProjectEntity>()
            )
            MigrationScratch.shared.hold(
                projects.map {
                    CarriedSpace(
                        id: $0.id,
                        name: $0.name,
                        createdAt: $0.createdAt,
                        updatedAt: $0.updatedAt,
                        lastOpenedAt: $0.lastOpenedAt
                    )
                }
            )
        },
        didMigrate: { context in
            for carried in MigrationScratch.shared.take() {
                context.insert(
                    SpaceEntity(
                        id: carried.id,
                        name: carried.name,
                        createdAt: carried.createdAt,
                        updatedAt: carried.updatedAt,
                        lastOpenedAt: carried.lastOpenedAt
                    )
                )
            }
            try context.save()
        }
    )

    /// Nothing to carry: two new tables and two new nullable columns, so the
    /// shape of version 3 against version 2 is the whole instruction.
    static let documentsArrive = MigrationStage.lightweight(
        fromVersion: SpaceSchemaV2.self,
        toVersion: SpaceSchemaV3.self
    )

    /// One nullable column on a text resource, so codes can sit under codes.
    static let codesNest = MigrationStage.lightweight(
        fromVersion: SpaceSchemaV3.self,
        toVersion: SpaceSchemaV4.self
    )
}

/// One row on its way across the stage.
struct CarriedSpace: Sendable, Equatable {
    let id: UUID
    let name: String
    let createdAt: Date
    let updatedAt: Date
    let lastOpenedAt: Date
}

/// The only state the two halves of a custom stage can share.
///
/// Not a plain global: the stage runs while the container is being opened,
/// which is not the main actor and not somewhere to assume one thread.
final class MigrationScratch: @unchecked Sendable {
    static let shared = MigrationScratch()

    private let lock = NSLock()
    private var spaces: [CarriedSpace] = []

    func hold(_ rows: [CarriedSpace]) {
        lock.lock()
        spaces = rows
        lock.unlock()
    }

    /// Emptied as it is read, so a second migration in the same process — the
    /// tests do exactly that — cannot see the last one's rows.
    func take() -> [CarriedSpace] {
        lock.lock()
        defer {
            spaces = []
            lock.unlock()
        }
        return spaces
    }
}

// MARK: - Opening the store

/// One place that knows the current schema and the way across to it.
///
/// Every container in the app and the tests comes from here, so there is no
/// chance of one of them listing the models by hand and quietly disagreeing
/// with the migration plan about what version it is on.
enum ConspireStore {
    static var schema: Schema { Schema(versionedSchema: SpaceSchemaV4.self) }

    static func container(configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(
            for: schema,
            migrationPlan: ConspireMigrationPlan.self,
            configurations: configuration
        )
    }

    static func container(at url: URL) throws -> ModelContainer {
        try container(configuration: ModelConfiguration(url: url))
    }
}
