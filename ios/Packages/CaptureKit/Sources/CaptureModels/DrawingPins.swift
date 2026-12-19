import Foundation

// Drawing pins (round 3, Part C): "check existing drawings" visits. The engineer opens a drawing that was downloaded
// with the project and drops a numbered pin where they checked something. Each pin says: as drawn, different (with the
// corrected values), or can't verify (with a reason), plus a photo. Pins are written to the optional package file
// `drawing_pins.json` (docs/PACKAGE_SCHEMA.md §13).
//
// A pin's place is only ever where the engineer tapped: `x_frac` / `y_frac` are fractions of the page as it is shown
// (0,0 = top-left corner, 1,1 = bottom-right). Nothing here computes or guesses a place.

/// What the engineer found at a pin.
public enum PinStatus: String, Codable, CaseIterable, Sendable {
    /// The house matches the drawing here. No value is typed: the drawing holds it.
    case confirmed
    /// The house differs from the drawing here. The corrected values live in a normal record; the pin points at it.
    case different
    /// Could not be checked here (covered, no access). A reason is required.
    case cantVerify = "cant_verify"

    /// The word on the big button.
    public var label: String {
        switch self {
        case .confirmed: return "As drawn"
        case .different: return "Different"
        case .cantVerify: return "Can't verify"
        }
    }
}

/// A drawing that carries pins: which Hub file, and which version of it, so a reader can tell what was pinned.
/// Never the file's NAME (names can contain client names).
public struct PinnedDrawing: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case pdf, image }
    /// Design Hub's file ID, as in the project download.
    public var fileID: String
    public var kind: Kind
    /// Number of pages (1 for an image). Null with a reason when the viewer could not tell.
    @Nullable public var pages: Int?
    /// Size in bytes and Hub's "last changed" time when the drawing was downloaded: together they name the version.
    /// Null with a reason when the download did not record them.
    @Nullable public var bytes: Int64?
    @Nullable public var updatedAt: String?
    public var nullReasons: [String: String]

    public init(fileID: String, kind: Kind, pages: Int?, bytes: Int64?, updatedAt: String?,
                nullReasons: [String: String] = [:]) {
        self.fileID = fileID; self.kind = kind; self.pages = pages; self.bytes = bytes; self.updatedAt = updatedAt
        self.nullReasons = nullReasons
    }
    enum CodingKeys: String, CodingKey {
        case fileID = "file_id", kind, pages, bytes, updatedAt = "updated_at", nullReasons = "null_reasons"
    }

    /// The fields that may be null, each then with a reason.
    public static let nullableFields = ["pages", "bytes", "updated_at"]
    public var nullFields: [String] {
        var out: [String] = []
        if pages == nil { out.append("pages") }
        if bytes == nil { out.append("bytes") }
        if updatedAt == nil { out.append("updated_at") }
        return out
    }
}

/// One numbered pin on a drawing.
public struct DrawingPin: Codable, Equatable, Sendable, Identifiable {
    /// "PIN-3". The number is never used again in the visit, also after the pin is deleted.
    public var id: String
    public var number: Int
    public var drawingFileID: String
    /// 1 = the first page.
    public var page: Int
    /// Where the engineer tapped, as fractions of the page as shown: 0,0 = top-left, 1,1 = bottom-right.
    public var xFrac: Double
    public var yFrac: Double
    /// The checklist item this pin is about. Null = a free note pin (something seen that no item asks for).
    @Nullable public var itemID: String?
    /// Null only on a free note pin.
    @Nullable public var status: PinStatus?
    /// Only for `different`: a copy of the corrected values, with the field names of the record in `elementIDs`.
    /// The record is where the values live; the validator checks the two are equal.
    @Nullable public var values: [String: JSONValue]?
    /// For `cantVerify`: why.
    @Nullable public var reason: String?
    public var photos: [String]
    /// Why the pin has no photo (required when `photos` is empty). Left out of the file when there is a photo.
    public var photoNullReason: String?
    public var elementIDs: [String]
    public var recordedBy: String
    public var recordedAt: String
    @Nullable public var note: String?
    /// Only in a correction: the visit the pin was carried from.
    public var carriedFromVisit: String?

    public init(id: String, number: Int, drawingFileID: String, page: Int, xFrac: Double, yFrac: Double,
                itemID: String?, status: PinStatus?, values: [String: JSONValue]? = nil, reason: String? = nil,
                photos: [String] = [], photoNullReason: String? = nil, elementIDs: [String] = [], recordedBy: String,
                recordedAt: String, note: String? = nil, carriedFromVisit: String? = nil) {
        self.id = id; self.number = number; self.drawingFileID = drawingFileID; self.page = page
        self.xFrac = xFrac; self.yFrac = yFrac; self.itemID = itemID; self.status = status; self.values = values
        self.reason = reason; self.photos = photos; self.photoNullReason = photoNullReason
        self.elementIDs = elementIDs; self.recordedBy = recordedBy; self.recordedAt = recordedAt; self.note = note
        self.carriedFromVisit = carriedFromVisit
    }
    enum CodingKeys: String, CodingKey {
        case id, number, drawingFileID = "drawing_file_id", page, xFrac = "x_frac", yFrac = "y_frac"
        case itemID = "item_id", status, values, reason, photos, photoNullReason = "photo_null_reason"
        case elementIDs = "element_ids", recordedBy = "recorded_by", recordedAt = "recorded_at", note
        case carriedFromVisit = "carried_from_visit"
    }

    public static let idPrefix = "PIN-"
    public static func id(number: Int) -> String { "\(idPrefix)\(number)" }
    public static func isPinID(_ s: String) -> Bool { s.hasPrefix(idPrefix) }

    /// Is the place inside the page? (Both fractions within 0...1, page 1 or later.)
    public var isOnPage: Bool { (0...1).contains(xFrac) && (0...1).contains(yFrac) && page >= 1 }
}

/// drawing_pins.json: the pins of one visit and the drawings they are on.
public struct DrawingPinsFile: Codable, Equatable, Sendable {
    public var formatVersion: String = PackageFormat.version
    public var projectNumber: String
    public var visitID: String
    public var drawings: [PinnedDrawing]
    public var pins: [DrawingPin]
    public init(projectNumber: String, visitID: String, drawings: [PinnedDrawing], pins: [DrawingPin]) {
        self.projectNumber = projectNumber; self.visitID = visitID; self.drawings = drawings; self.pins = pins
    }
    enum CodingKeys: String, CodingKey {
        case formatVersion = "format_version", projectNumber = "project_number", visitID = "visit_id", drawings, pins
    }
}

extension PackageFormat {
    /// Optional file: written only when the visit has at least one pin.
    public static let drawingPins = "drawing_pins.json"
}

/// The pins as the visit draft keeps them (journaled like every other change).
public struct DrawingPinsDraft: Codable, Equatable, Sendable {
    public var pins: [DrawingPin] = []
    /// Every drawing a pin was dropped on, by file ID (the version seen when the last pin on it was saved).
    public var drawings: [PinnedDrawing] = []
    /// The highest pin number ever given in this visit. A deleted pin's number is never given again.
    public var lastNumber: Int = 0
    public init() {}
}

extension VisitDraft {
    /// The visit's pins, in the order they were dropped.
    public var pins: [DrawingPin] { drawingPins?.pins ?? [] }

    /// The number the next new pin gets.
    public var nextPinNumber: Int { (drawingPins?.lastNumber ?? 0) + 1 }

    /// drawing_pins.json for this visit, or nil when it has no pins (then the file is not written). `drawings` lists
    /// only drawings that still carry a pin.
    public var drawingPinsFile: DrawingPinsFile? {
        guard let state = drawingPins, !state.pins.isEmpty else { return nil }
        let used = Set(state.pins.map(\.drawingFileID))
        return DrawingPinsFile(projectNumber: project.projectNumber ?? "", visitID: visitID,
                               drawings: state.drawings.filter { used.contains($0.fileID) }, pins: state.pins)
    }

    /// One saved record as flat package JSON, with the list it is in and that list's value fields.
    public struct RecordTree: Equatable, Sendable {
        /// The package list: "members", "foundations", "floors", ...
        public var list: String
        public var id: String
        public var fields: [String: JSONValue]
        public var valueFields: [String]
        /// Unique in the visit: floors are named per building, so their key carries the building.
        public var key: String { list == "floors" ? "floors/\(fields["building_id"]?.stringValue ?? "")/\(id)" : "\(list)/\(id)" }
    }

    /// Every record of the visit, floors included, as package JSON.
    public func recordTrees() -> [RecordTree] {
        var out: [RecordTree] = []
        func add<V>(_ name: String, _ list: [Record<V>]) {
            for r in list {
                if case .object(let o)? = try? PackageJSON.tree(r) {
                    out.append(RecordTree(list: name, id: r.id, fields: o, valueFields: V.valueFields))
                }
            }
        }
        let f = floorplan, s = structure
        add("buildings", f.buildings); add("floors", f.floors); add("wall_types", f.wallTypes); add("walls", f.walls)
        add("openings", f.openings); add("rooms", f.rooms)
        add("members", s.members); add("foundations", s.foundations); add("sheathing", s.sheathing)
        add("hardware", s.hardware); add("chimneys", s.chimneys); add("roofing", s.roofing)
        add("post_supports", s.postSupports)
        add("ground_slopes", site.groundSlopes); add("property_lines", site.propertyLines)
        add("nearby_structures", site.nearbyStructures); add("utilities", site.utilities)
        add("measurements", measurements.measurements)
        return out
    }
}
