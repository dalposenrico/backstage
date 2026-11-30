import Foundation
import AppKit
import SwiftUI

struct ProjectArtwork: Codable, Equatable {
    let filename: String
    let creator: String?
    let sourceURL: URL?
    let license: String?
}

enum ArtworkCropPosition: String, Codable, CaseIterable {
    case topLeading, top, topTrailing, leading, center, trailing, bottomLeading, bottom, bottomTrailing

    var alignment: Alignment {
        switch self {
        case .topLeading: return .topLeading
        case .top: return .top
        case .topTrailing: return .topTrailing
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        case .bottomLeading: return .bottomLeading
        case .bottom: return .bottom
        case .bottomTrailing: return .bottomTrailing
        }
    }

    var horizontalBias: CGFloat {
        switch self {
        case .topLeading, .leading, .bottomLeading: return 1
        case .topTrailing, .trailing, .bottomTrailing: return -1
        default: return 0
        }
    }

    var verticalBias: CGFloat {
        switch self {
        case .topLeading, .top, .topTrailing: return 1
        case .bottomLeading, .bottom, .bottomTrailing: return -1
        default: return 0
        }
    }
}

enum ArtworkSearchProvider: String, CaseIterable, Identifiable {
    case openverse = "Openverse"
    case unsplash = "Unsplash"

    var id: String { rawValue }
}

struct ArtworkSearchResult: Identifiable, Equatable {
    let id: String
    let provider: ArtworkSearchProvider
    let title: String?
    let thumbnailURL: URL?
    let imageURL: URL?
    let creator: String?
    let landingURL: URL?
    let license: String?
    let unsplashDownloadLocation: URL?
}

struct OpenverseImage: Identifiable, Decodable {
    let id: String
    let title: String?
    private let thumbnailString: String?
    private let imageURLString: String?
    let creator: String?
    private let landingURLString: String?
    let license: String?

    var thumbnail: URL? { thumbnailString.flatMap(URL.init(string:)) }
    var url: URL? { imageURLString.flatMap(URL.init(string:)) }
    var foreignLandingURL: URL? { landingURLString.flatMap(URL.init(string:)) }

    enum CodingKeys: String, CodingKey {
        case id, title, creator, license
        case thumbnailString = "thumbnail"
        case imageURLString = "url"
        case landingURLString = "foreign_landing_url"
    }

    func toSearchResult() -> ArtworkSearchResult {
        ArtworkSearchResult(
            id: "openverse-\(id)",
            provider: .openverse,
            title: title,
            thumbnailURL: thumbnail,
            imageURL: url ?? thumbnail,
            creator: creator,
            landingURL: foreignLandingURL,
            license: license?.uppercased(),
            unsplashDownloadLocation: nil
        )
    }
}

private struct OpenverseResponse: Decodable { let results: [OpenverseImage] }

private struct UnsplashSearchResponse: Decodable {
    let results: [UnsplashPhoto]
}

private struct UnsplashPhoto: Decodable {
    struct URLs: Decodable {
        let regular: String?
        let small: String?
    }
    struct User: Decodable {
        let name: String?
    }
    struct Links: Decodable {
        let html: String?
        let downloadLocation: String?

        enum CodingKeys: String, CodingKey {
            case html
            case downloadLocation = "download_location"
        }
    }

    let id: String
    let altDescription: String?
    let description: String?
    let urls: URLs
    let user: User?
    let links: Links?

    enum CodingKeys: String, CodingKey {
        case id, description, urls, user, links
        case altDescription = "alt_description"
    }

    func toSearchResult() -> ArtworkSearchResult {
        ArtworkSearchResult(
            id: "unsplash-\(id)",
            provider: .unsplash,
            title: altDescription ?? description,
            thumbnailURL: urls.small.flatMap(URL.init(string:)),
            imageURL: (urls.regular ?? urls.small).flatMap(URL.init(string:)),
            creator: user?.name,
            landingURL: links?.html.flatMap(URL.init(string:)),
            license: "UNSPLASH",
            unsplashDownloadLocation: links?.downloadLocation.flatMap(URL.init(string:))
        )
    }
}

@MainActor
final class ProjectArtworkStore: ObservableObject {
    static let unsplashKeyDefaultsKey = "unsplashAccessKey"
    static let searchProviderDefaultsKey = "artworkSearchProvider"

    @Published private(set) var artwork: [String: ProjectArtwork] = [:]
    @Published private(set) var coverIdeas: [String: [ProjectArtwork]] = [:]
    @Published private(set) var cropPositions: [String: ArtworkCropPosition] = [:]
    @Published var searchResults: [ArtworkSearchResult] = []
    @Published var searchProvider: ArtworkSearchProvider {
        didSet {
            UserDefaults.standard.set(searchProvider.rawValue, forKey: Self.searchProviderDefaultsKey)
        }
    }
    @Published var unsplashAccessKey: String {
        didSet {
            UserDefaults.standard.set(unsplashAccessKey, forKey: Self.unsplashKeyDefaultsKey)
        }
    }
    @Published var isSearching = false
    @Published var searchError: String?

    var hasUnsplashKey: Bool {
        !unsplashAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var needsUnsplashKey: Bool {
        searchProvider == .unsplash && !hasUnsplashKey
    }

    private let metadataURL: URL
    private let ideasURL: URL
    private let artworkDirectory: URL
    private let cropURL: URL
    private let imageCache = NSCache<NSURL, NSImage>()

    init() {
        let savedKey = UserDefaults.standard.string(forKey: Self.unsplashKeyDefaultsKey) ?? ""
        self.unsplashAccessKey = savedKey
        if let rawProvider = UserDefaults.standard.string(forKey: Self.searchProviderDefaultsKey),
           let savedProvider = ArtworkSearchProvider(rawValue: rawProvider) {
            self.searchProvider = savedProvider
        } else {
            self.searchProvider = .openverse
        }

        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Backstage", isDirectory: true)
        artworkDirectory = support.appendingPathComponent("Project Artwork", isDirectory: true)
        metadataURL = support.appendingPathComponent("project-artwork.json")
        ideasURL = support.appendingPathComponent("project-artwork-options.json")
        cropURL = support.appendingPathComponent("project-artwork-crops.json")
        try? FileManager.default.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: metadataURL),
           let saved = try? JSONDecoder().decode([String: ProjectArtwork].self, from: data) {
            artwork = saved
        }
        if let data = try? Data(contentsOf: ideasURL),
           let saved = try? JSONDecoder().decode([String: [ProjectArtwork]].self, from: data) {
            coverIdeas = saved
        }
        if let data = try? Data(contentsOf: cropURL),
           let saved = try? JSONDecoder().decode([String: ArtworkCropPosition].self, from: data) {
            cropPositions = saved
        }
    }

    func imageURL(for project: Project) -> URL? {
        guard let item = artwork[project.folderURL.path] else { return nil }
        let url = artworkDirectory.appendingPathComponent(item.filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func image(for project: Project) -> NSImage? {
        guard let item = artwork[project.folderURL.path] else { return nil }
        return image(for: item)
    }

    func metadata(for project: Project) -> ProjectArtwork? { artwork[project.folderURL.path] }

    func cropPosition(for project: Project) -> ArtworkCropPosition {
        cropPositions[project.folderURL.path] ?? .center
    }

    func setCropPosition(_ position: ArtworkCropPosition, for project: Project) {
        cropPositions[project.folderURL.path] = position
        persist()
    }

    func ideas(for project: Project) -> [ProjectArtwork] {
        coverIdeas[project.folderURL.path] ?? artwork[project.folderURL.path].map { [$0] } ?? []
    }

    func imageURL(for item: ProjectArtwork) -> URL? {
        let url = artworkDirectory.appendingPathComponent(item.filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func image(for item: ProjectArtwork) -> NSImage? {
        let url = artworkDirectory.appendingPathComponent(item.filename)
        if let cached = imageCache.object(forKey: url as NSURL) { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        imageCache.setObject(image, forKey: url as NSURL)
        return image
    }

    func activate(_ item: ProjectArtwork, for project: Project) {
        artwork[project.folderURL.path] = item
        persist()
    }

    func chooseLocalImage(for project: Project) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose artwork for \(project.name)"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in try? self?.saveImage(from: url, for: project, metadata: nil) }
        }
    }

    func search(_ query: String, provider: ArtworkSearchProvider? = nil) async {
        if let provider { searchProvider = provider }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if searchProvider == .unsplash && !hasUnsplashKey {
            searchResults = []
            searchError = nil
            return
        }

        isSearching = true
        searchError = nil
        defer { isSearching = false }

        switch searchProvider {
        case .openverse:
            await searchOpenverse(trimmed)
        case .unsplash:
            await searchUnsplash(trimmed)
        }
    }

    private func searchOpenverse(_ trimmed: String) async {
        var components = URLComponents(string: "https://api.openverse.org/v1/images/")!
        components.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "categories", value: "photograph"),
            URLQueryItem(name: "mature", value: "false"),
            URLQueryItem(name: "extension", value: "jpg"),
            URLQueryItem(name: "aspect_ratio", value: "square"),
            URLQueryItem(name: "page_size", value: "20")
        ]
        do {
            var request = URLRequest(url: components.url!, timeoutInterval: 20)
            request.setValue("goodvibrations-HQ/1.0 (macOS; artwork browser)", forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard http.statusCode == 200 else {
                if http.statusCode == 429 {
                    searchError = "Openverse is receiving too many searches right now. Wait a moment, then try again."
                    return
                }
                searchError = "Openverse returned an error (\(http.statusCode)). Try again in a moment."
                return
            }
            searchResults = try JSONDecoder().decode(OpenverseResponse.self, from: data).results.map { $0.toSearchResult() }
        } catch {
            if let decodingError = error as? DecodingError {
                searchError = "Openverse sent an unexpected result. Try another search. (\(decodingError.shortDescription))"
            } else {
                searchError = "Couldn’t reach Openverse. Check your connection and try again."
            }
        }
    }

    private func searchUnsplash(_ trimmed: String) async {
        let key = unsplashAccessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            searchResults = []
            searchError = nil
            return
        }

        var components = URLComponents(string: "https://api.unsplash.com/search/photos")!
        components.queryItems = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "orientation", value: "squarish"),
            URLQueryItem(name: "content_filter", value: "high"),
            URLQueryItem(name: "per_page", value: "20")
        ]
        do {
            var request = URLRequest(url: components.url!, timeoutInterval: 20)
            request.setValue("Client-ID \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("v1", forHTTPHeaderField: "Accept-Version")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard http.statusCode == 200 else {
                switch http.statusCode {
                case 401:
                    searchError = "Unsplash rejected this Access Key (401). Double-check the key and try again."
                case 403, 429:
                    searchError = "Unsplash rate limit reached (\(http.statusCode)). Wait a moment, then try again."
                default:
                    searchError = "Unsplash returned an error (\(http.statusCode)). Try again in a moment."
                }
                return
            }
            searchResults = try JSONDecoder().decode(UnsplashSearchResponse.self, from: data).results.map { $0.toSearchResult() }
        } catch {
            if let decodingError = error as? DecodingError {
                searchError = "Unsplash sent an unexpected result. Try another search. (\(decodingError.shortDescription))"
            } else {
                searchError = "Couldn’t reach Unsplash. Check your connection and try again."
            }
        }
    }

    func trackUnsplashDownloadIfNeeded(for item: ArtworkSearchResult) {
        guard item.provider == .unsplash,
              let downloadLocation = item.unsplashDownloadLocation else { return }
        let key = unsplashAccessKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }

        Task.detached(priority: .utility) {
            var request = URLRequest(url: downloadLocation, timeoutInterval: 10)
            request.setValue("Client-ID \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("v1", forHTTPHeaderField: "Accept-Version")
            _ = try? await URLSession.shared.data(for: request)
        }
    }

    func select(_ image: ArtworkSearchResult, for project: Project) async throws {
        guard let remoteURL = image.imageURL ?? image.thumbnailURL else { throw URLError(.badURL) }
        trackUnsplashDownloadIfNeeded(for: image)
        let (temporaryURL, _) = try await URLSession.shared.download(from: remoteURL)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        try saveImage(
            from: temporaryURL,
            for: project,
            metadata: ProjectArtwork(filename: "", creator: image.creator, sourceURL: image.landingURL, license: image.license)
        )
    }

    func selectImageURL(_ remoteURL: URL, for project: Project) async throws {
        let (temporaryURL, _) = try await URLSession.shared.download(from: remoteURL)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        try saveImage(from: temporaryURL, for: project, metadata: nil)
    }

    func remove(for project: Project) {
        for item in ideas(for: project) {
            if let existing = imageURL(for: item) {
                imageCache.removeObject(forKey: existing as NSURL)
                try? FileManager.default.removeItem(at: existing)
            }
        }
        artwork.removeValue(forKey: project.folderURL.path)
        coverIdeas.removeValue(forKey: project.folderURL.path)
        cropPositions.removeValue(forKey: project.folderURL.path)
        persist()
    }

    private func saveImage(from source: URL, for project: Project, metadata: ProjectArtwork?) throws {
        let filename = UUID().uuidString + ".jpg"
        let destination = artworkDirectory.appendingPathComponent(filename)
        guard let image = NSImage(contentsOf: source),
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try jpeg.write(to: destination, options: .atomic)
        imageCache.setObject(image, forKey: destination as NSURL)
        let previous = artwork[project.folderURL.path]
        let item = ProjectArtwork(
            filename: filename,
            creator: metadata?.creator,
            sourceURL: metadata?.sourceURL,
            license: metadata?.license
        )
        artwork[project.folderURL.path] = item
        var ideas = coverIdeas[project.folderURL.path] ?? []
        if let previous, !ideas.contains(previous) { ideas.append(previous) }
        if !ideas.contains(item) { ideas.append(item) }
        coverIdeas[project.folderURL.path] = ideas
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(artwork) else { return }
        try? data.write(to: metadataURL, options: .atomic)
        if let ideasData = try? JSONEncoder().encode(coverIdeas) {
            try? ideasData.write(to: ideasURL, options: .atomic)
        }
        if let cropData = try? JSONEncoder().encode(cropPositions) {
            try? cropData.write(to: cropURL, options: .atomic)
        }
    }
}

private extension DecodingError {
    var shortDescription: String {
        switch self {
        case .dataCorrupted: return "invalid data"
        case .keyNotFound: return "missing field"
        case .typeMismatch: return "unexpected field"
        case .valueNotFound: return "empty field"
        @unknown default: return "decoding error"
        }
    }
}
