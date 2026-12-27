import SwiftUI

// MARK: - Portable Sync Manifest (Schema v1 — matches Mac ListeningSyncExporter)

struct ListeningSyncManifest: Codable, Equatable {
    static let currentSchemaVersion = 1
    static let manifestFilename = "listening-library.json"

    let schemaVersion: Int
    let exportedAt: Date
    let folders: [ListeningSyncFolder]
    let playlists: [ListeningSyncPlaylist]

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

struct ListeningSyncFolder: Codable, Equatable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let parentFolderID: UUID?
    let isPinned: Bool
    let createdAt: Date
    let updatedAt: Date
}

struct ListeningSyncCover: Codable, Equatable, Hashable {
    let imageRelativePath: String?
    let gradientID: String
    let cropPosition: String
}

struct ListeningSyncMarker: Codable, Equatable, Identifiable, Hashable, Sendable {
    let id: String
    let fraction: Double
    let endFraction: Double?
    let title: String
    let note: String
    let isAbletonLocator: Bool
}

struct ListeningSyncTrack: Codable, Equatable, Identifiable, Hashable {
    let id: UUID
    let title: String
    let audioRelativePath: String
    let fileExtension: String
    let fileSizeBytes: Int64?
    let duration: TimeInterval?
    let bpm: Double?
    let key: String?
    let notes: String
    let isFavorite: Bool
    let addedAt: Date
    let markers: [ListeningSyncMarker]?

    var sortedMarkers: [ListeningSyncMarker] {
        (markers ?? []).sorted { $0.fraction < $1.fraction }
    }

    var bpmLabel: String? {
        guard let bpm, bpm > 0 else { return nil }
        return bpm.rounded() == bpm ? "\(Int(bpm))" : String(format: "%.1f", bpm)
    }

    var formattedDuration: String? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        return duration.mmss
    }
}

struct ListeningSyncPlaylist: Codable, Equatable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let subtitle: String
    let folderID: UUID?
    let isPinned: Bool
    let cover: ListeningSyncCover
    let tracks: [ListeningSyncTrack]
    let createdAt: Date
    let updatedAt: Date

    var totalDuration: TimeInterval {
        tracks.compactMap(\.duration).reduce(0, +)
    }

    var favoriteCount: Int {
        tracks.filter(\.isFavorite).count
    }
}

enum ListeningSortOption: String, CaseIterable, Identifiable {
    case recentlyUpdated = "Recently Updated"
    case name = "Name"
    case dateCreated = "Date Created"

    var id: String { rawValue }
}

// MARK: - Gradient Presets (matches Mac ListeningStore)

struct ListeningGradientPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let colorsHex: [String]

    var colors: [Color] {
        colorsHex.map { Color(hex: $0) }
    }

    static let presets: [ListeningGradientPreset] = [
        ListeningGradientPreset(id: "obsidian", name: "Obsidian", colorsHex: ["1C1E24", "2D323D"]),
        ListeningGradientPreset(id: "lavender", name: "Lavender Mist", colorsHex: ["C9BEE8", "9F93C9"]),
        ListeningGradientPreset(id: "cobalt", name: "Dreamy Glow", colorsHex: ["60D2E8", "685CE0"]),
        ListeningGradientPreset(id: "chrome", name: "Brushed Chrome", colorsHex: ["9BA4B5", "394867"]),
        ListeningGradientPreset(id: "acid", name: "Acid Yellow", colorsHex: ["F6FF00", "D5E600"]),
        ListeningGradientPreset(id: "sunset", name: "Amber Dusk", colorsHex: ["F5B08B", "C96B4B"]),
        ListeningGradientPreset(id: "mint", name: "Sage Gradient", colorsHex: ["A8E6CF", "E295A8"]),
        ListeningGradientPreset(id: "midnight", name: "Midnight Blue", colorsHex: ["173A42", "29344D"])
    ]

    static func preset(for id: String) -> ListeningGradientPreset {
        presets.first { $0.id == id } ?? presets[0]
    }
}

// MARK: - Helpers

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    static let gvBg = Color(hex: "0F1013")
    static let gvSurface = Color(hex: "181A20")
    static let gvElevated = Color(hex: "22252D")
    static let gvBorder = Color.white.opacity(0.08)
    static let gvAccent = Color(hex: "E9F056")
}

extension TimeInterval {
    var mmss: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let total = Int(rounded(.down))
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

struct CropBias {
    let x: CGFloat
    let y: CGFloat

    static func forPosition(_ raw: String) -> CropBias {
        switch raw {
        case "topLeading": return CropBias(x: 1, y: 1)
        case "top": return CropBias(x: 0, y: 1)
        case "topTrailing": return CropBias(x: -1, y: 1)
        case "leading": return CropBias(x: 1, y: 0)
        case "trailing": return CropBias(x: -1, y: 0)
        case "bottomLeading": return CropBias(x: 1, y: -1)
        case "bottom": return CropBias(x: 0, y: -1)
        case "bottomTrailing": return CropBias(x: -1, y: -1)
        default: return CropBias(x: 0, y: 0)
        }
    }
}
