import Foundation

// MARK: - Folder tree node
// Each node is either an organizational folder (children non-empty, project == nil)
// or an Ableton project leaf (project non-nil, children empty).
struct FolderNode: Identifiable, Codable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let project: Project?
    let children: [FolderNode]
    let projectCount: Int
    let cachedProjects: [Project]

    private enum CodingKeys: String, CodingKey {
        case url, name, project, children
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let url = try c.decode(URL.self, forKey: .url)
        let name = try c.decode(String.self, forKey: .name)
        let project = try c.decodeIfPresent(Project.self, forKey: .project)
        let children = try c.decode([FolderNode].self, forKey: .children)
        self.init(url: url, name: name, project: project, children: children)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(url, forKey: .url)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(project, forKey: .project)
        try c.encode(children, forKey: .children)
    }

    init(url: URL, name: String, project: Project?, children: [FolderNode]) {
        self.url = url
        self.name = name
        self.project = project
        self.children = children
        if let project {
            self.projectCount = 1
            self.cachedProjects = [project]
        } else {
            self.projectCount = children.reduce(0) { $0 + $1.projectCount }
            self.cachedProjects = children.flatMap(\.cachedProjects)
        }
    }

    var isProject: Bool { project != nil }

    func allProjects() -> [Project] {
        cachedProjects
    }

    var firstProject: Project? {
        if let p = project { return p }
        for child in children {
            if let first = child.firstProject { return first }
        }
        return nil
    }
}

extension FolderNode {
    func replacingProject(_ project: Project) -> FolderNode {
        if url == project.folderURL {
            return FolderNode(url: url, name: project.name, project: project, children: [])
        }
        return FolderNode(
            url: url,
            name: name,
            project: self.project,
            children: children.map { $0.replacingProject(project) }
        )
    }
}

extension Array where Element == FolderNode {
    func findNode(at url: URL) -> FolderNode? {
        for node in self {
            if node.url == url { return node }
            if let match = node.children.findNode(at: url) { return match }
        }
        return nil
    }
}

// MARK: - Project
struct Project: Identifiable, Hashable, Codable, Sendable {
    var id: URL { folderURL }
    let name: String
    let folderURL: URL
    let tracks: [Track]          // audio exports (wav, mp3, etc.)
    let versions: [AbletonVersion] // .als project files
    let creationDate: Date?
    let tags: [String]
    let bpm: Double?
    let plugins: [String]
    let activity: ProjectActivity
    let latestModification: Date
    let key: String?
    let timeSignature: String?
    let liveVersion: String?
    let tracksCount: Int?
    let samplesCount: Int?
    let isOffloaded: Bool
    let offloadedFreedBytes: Int64?
    let offloadedArchiveURL: URL?
    let sortedTracks: [Track]
    let newestAbletonVersion: AbletonVersion?
    let extractedVersionNumber: String?
    let exportGroups: [ExportGroup]

    private enum CodingKeys: String, CodingKey {
        case name, folderURL, tracks, versions, creationDate, tags, bpm, plugins
        case activity, latestModification, key, timeSignature, liveVersion
        case tracksCount, samplesCount, isOffloaded, offloadedFreedBytes, offloadedArchiveURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try c.decode(String.self, forKey: .name),
            folderURL: try c.decode(URL.self, forKey: .folderURL),
            tracks: try c.decode([Track].self, forKey: .tracks),
            versions: try c.decode([AbletonVersion].self, forKey: .versions),
            creationDate: try c.decodeIfPresent(Date.self, forKey: .creationDate),
            tags: try c.decode([String].self, forKey: .tags),
            bpm: try c.decodeIfPresent(Double.self, forKey: .bpm),
            plugins: try c.decode([String].self, forKey: .plugins),
            activity: try c.decode(ProjectActivity.self, forKey: .activity),
            latestModification: try c.decodeIfPresent(Date.self, forKey: .latestModification),
            key: try c.decodeIfPresent(String.self, forKey: .key),
            timeSignature: try c.decodeIfPresent(String.self, forKey: .timeSignature),
            liveVersion: try c.decodeIfPresent(String.self, forKey: .liveVersion),
            tracksCount: try c.decodeIfPresent(Int.self, forKey: .tracksCount),
            samplesCount: try c.decodeIfPresent(Int.self, forKey: .samplesCount),
            isOffloaded: try c.decodeIfPresent(Bool.self, forKey: .isOffloaded) ?? false,
            offloadedFreedBytes: try c.decodeIfPresent(Int64.self, forKey: .offloadedFreedBytes),
            offloadedArchiveURL: try c.decodeIfPresent(URL.self, forKey: .offloadedArchiveURL)
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(folderURL, forKey: .folderURL)
        try c.encode(tracks, forKey: .tracks)
        try c.encode(versions, forKey: .versions)
        try c.encodeIfPresent(creationDate, forKey: .creationDate)
        try c.encode(tags, forKey: .tags)
        try c.encodeIfPresent(bpm, forKey: .bpm)
        try c.encode(plugins, forKey: .plugins)
        try c.encode(activity, forKey: .activity)
        try c.encode(latestModification, forKey: .latestModification)
        try c.encodeIfPresent(key, forKey: .key)
        try c.encodeIfPresent(timeSignature, forKey: .timeSignature)
        try c.encodeIfPresent(liveVersion, forKey: .liveVersion)
        try c.encodeIfPresent(tracksCount, forKey: .tracksCount)
        try c.encodeIfPresent(samplesCount, forKey: .samplesCount)
        try c.encode(isOffloaded, forKey: .isOffloaded)
        try c.encodeIfPresent(offloadedFreedBytes, forKey: .offloadedFreedBytes)
        try c.encodeIfPresent(offloadedArchiveURL, forKey: .offloadedArchiveURL)
    }

    var primaryTrack: Track? {
        sortedTracks.first
    }

    var savedSpaceFormatted: String? {
        guard let bytes = offloadedFreedBytes, bytes > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useAll]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    init(
        name: String,
        folderURL: URL,
        tracks: [Track],
        versions: [AbletonVersion],
        creationDate: Date?,
        tags: [String],
        bpm: Double?,
        plugins: [String],
        activity: ProjectActivity,
        latestModification: Date? = nil,
        key: String? = nil,
        timeSignature: String? = nil,
        liveVersion: String? = nil,
        tracksCount: Int? = nil,
        samplesCount: Int? = nil,
        isOffloaded: Bool = false,
        offloadedFreedBytes: Int64? = nil,
        offloadedArchiveURL: URL? = nil
    ) {
        self.name = name
        self.folderURL = folderURL
        self.tracks = tracks
        self.versions = versions
        self.creationDate = creationDate
        self.tags = tags
        self.bpm = bpm
        self.plugins = plugins
        self.activity = activity
        self.latestModification = latestModification ?? ((tracks.compactMap(\.modificationDate) + versions.compactMap(\.modificationDate)).max() ?? .distantPast)
        self.key = key
        self.timeSignature = timeSignature
        self.liveVersion = liveVersion
        self.tracksCount = tracksCount
        self.samplesCount = samplesCount
        self.isOffloaded = isOffloaded
        self.offloadedFreedBytes = offloadedFreedBytes
        self.offloadedArchiveURL = offloadedArchiveURL

        let newest = versions.max { ($0.modificationDate ?? .distantPast) < ($1.modificationDate ?? .distantPast) }
        self.newestAbletonVersion = newest
        let sorted = tracks.sorted {
            ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast)
        }
        self.sortedTracks = sorted
        let grouped = Dictionary(grouping: sorted) { $0.relativeFolder }
        self.exportGroups = grouped.map { ExportGroup(folder: $0.key, tracks: $0.value) }
            .sorted {
                if $0.folder.isEmpty != $1.folder.isEmpty { return $0.folder.isEmpty }
                return $0.folder.localizedCompare($1.folder) == .orderedAscending
            }
        self.extractedVersionNumber = Project.extractVersionNumber(from: name)
            ?? newest.flatMap { Project.extractVersionNumber(from: $0.displayName) }
    }

    private static let versionRegex: NSRegularExpression? = {
        let pattern = #"(?i)(?:^|[\s_\-\.])v([0-9]+(?:\.[0-9]+)?)(?:[\s_\-\.]|$)"#
        return try? NSRegularExpression(pattern: pattern)
    }()

    static func extractVersionNumber(from string: String) -> String? {
        guard let regex = versionRegex,
              let match = regex.firstMatch(in: string, range: NSRange(location: 0, length: (string as NSString).length)),
              match.range(at: 1).location != NSNotFound else {
            return nil
        }
        let num = (string as NSString).substring(with: match.range(at: 1))
        return "v\(num)"
    }

    var hasExports: Bool { !tracks.isEmpty }

    var bpmLabel: String? {
        guard let bpm else { return nil }
        return bpm.rounded() == bpm ? String(Int(bpm)) : String(format: "%.1f", bpm)
    }

    var contentLabel: String {
        if let t = tracksCount {
            let s = samplesCount ?? 0
            return "\(t) tracks, \(s) samples"
        }
        if !tracks.isEmpty {
            return "\(tracks.count) export\(tracks.count == 1 ? "" : "s")"
        }
        if !versions.isEmpty {
            return "\(versions.count) version\(versions.count == 1 ? "" : "s")"
        }
        return "—"
    }

    var displayKey: String {
        key ?? "C major *"
    }

    var displayTimeSignature: String {
        timeSignature ?? "4/4"
    }

    var displayLiveVersion: String {
        liveVersion ?? (versions.isEmpty ? "—" : "Live")
    }

    var latestSavedItem: (name: String, date: Date)? {
        let newestTrack = sortedTracks.first
        let newestVersion = newestAbletonVersion
        if let t = newestTrack, let v = newestVersion {
            let tDate = t.modificationDate ?? .distantPast
            let vDate = v.modificationDate ?? .distantPast
            return tDate >= vDate ? (t.displayName, tDate) : (v.displayName, vDate)
        } else if let t = newestTrack {
            return t.modificationDate.map { (t.displayName, $0) }
        } else if let v = newestVersion {
            return v.modificationDate.map { (v.displayName, $0) }
        }
        return nil
    }
}

struct ExportGroup: Identifiable, Hashable, Sendable {
    var id: String { folder }
    let folder: String
    let tracks: [Track]
}

struct ProjectActivity: Codable, Hashable, Sendable {
    let backupCount: Int
    let sessionCount: Int
    let estimatedWorkTime: TimeInterval
    let firstSave: Date?
    let latestSave: Date?

    /// A deliberately simple activity scale, not a claim about song completion.
    /// Thirty Ableton backups fills the meter; deeply worked projects can exceed 100%.
    var activityPercent: Int {
        Int((Double(backupCount) / 30.0 * 100).rounded())
    }

    init(
        backupCount: Int = 0,
        sessionCount: Int = 0,
        estimatedWorkTime: TimeInterval = 0,
        firstSave: Date? = nil,
        latestSave: Date? = nil
    ) {
        self.backupCount = backupCount
        self.sessionCount = sessionCount
        self.estimatedWorkTime = estimatedWorkTime
        self.firstSave = firstSave
        self.latestSave = latestSave
    }
}

// MARK: - Track (audio export)
struct Track: Identifiable, Hashable, Codable, Sendable {
    var id: URL { url }
    let url: URL
    let modificationDate: Date?
    let creationDate: Date?
    let relativeFolder: String

    var displayName: String {
        url.deletingPathExtension().lastPathComponent
    }

    var fileExtension: String {
        url.pathExtension.lowercased()
    }
}

// MARK: - AbletonVersion (.als project file)
struct AbletonVersion: Identifiable, Hashable, Codable, Sendable {
    var id: URL { url }
    let url: URL
    let modificationDate: Date?
    let creationDate: Date?

    var displayName: String {
        url.deletingPathExtension().lastPathComponent
    }
}

// MARK: - Track group (name-based versioning, kept for potential future use)
struct TrackGroup: Identifiable {
    let id = UUID()
    let baseName: String
    let tracks: [Track]

    var isSingle: Bool { tracks.count == 1 }
}

// MARK: - Navigation & Sidebar Models

enum SidebarSection: Equatable {
    case all
    case recents
    case favorites
    case autoOffloadReady
    case folder(URL)
}

enum WorkspaceSection: String, CaseIterable, Identifiable {
    case library, listening, project, home, releases, tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .library: return "Library"
        case .listening: return "Listening"
        case .project: return "Project"
        case .home: return "Studio hub"
        case .releases: return "Releases"
        case .tools: return "Tools"
        }
    }

    var icon: String {
        switch self {
        case .library: return "line.3.horizontal"
        case .listening: return "headphones"
        case .project: return "waveform"
        case .home: return "sparkles"
        case .releases: return "shippingbox"
        case .tools: return "wrench.and.screwdriver"
        }
    }
}

