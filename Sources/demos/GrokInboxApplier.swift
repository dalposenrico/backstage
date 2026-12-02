import Foundation

/// Applies queued remote MCP mutations written to `grok-pending-inbox.json`
/// directly through the app's @MainActor stores so live UI state stays in sync.
@MainActor
final class GrokInboxApplier {
    static let shared = GrokInboxApplier()

    nonisolated private static let defaultDirectory: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("Backstage", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private let inboxURL: URL
    private let appliedIDsURL: URL
    private var timer: Timer?

    private weak var appStore: AppStore?
    private weak var progressStore: ProjectProgressStore?
    private weak var notesStore: ProjectNotesStore?
    private weak var todoStore: ProjectTodoStore?
    private weak var metadataStore: ProjectMetadataStore?
    private weak var dailyFocusStore: DailyFocusStore?

    init(
        inboxURL: URL = GrokInboxApplier.defaultDirectory.appendingPathComponent("grok-pending-inbox.json"),
        appliedIDsURL: URL = GrokInboxApplier.defaultDirectory.appendingPathComponent("grok-applied-ids.json")
    ) {
        self.inboxURL = inboxURL
        self.appliedIDsURL = appliedIDsURL
    }

    func configure(
        appStore: AppStore,
        progressStore: ProjectProgressStore,
        notesStore: ProjectNotesStore,
        todoStore: ProjectTodoStore,
        metadataStore: ProjectMetadataStore,
        dailyFocusStore: DailyFocusStore,
        startPolling: Bool = true
    ) {
        self.appStore = appStore
        self.progressStore = progressStore
        self.notesStore = notesStore
        self.todoStore = todoStore
        self.metadataStore = metadataStore
        self.dailyFocusStore = dailyFocusStore

        processInbox()
        if startPolling {
            startTimerIfNeeded()
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.processInbox()
            }
        }
    }

    func processInbox() {
        guard FileManager.default.fileExists(atPath: inboxURL.path),
              let data = try? Data(contentsOf: inboxURL),
              !data.isEmpty,
              let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              !rawArray.isEmpty else {
            return
        }

        var appliedIDs = loadAppliedIDs()
        var appliedSet = Set(appliedIDs)
        var remaining: [[String: Any]] = []
        var didChangeApplied = false

        for dict in rawArray {
            guard let id = dict["id"] as? String, !id.isEmpty else { continue }
            if appliedSet.contains(id) {
                continue
            }

            let status = applyMutation(dict)
            switch status {
            case .applied:
                appliedSet.insert(id)
                appliedIDs.append(id)
                didChangeApplied = true
            case .deferUntilProjectsLoaded:
                remaining.append(dict)
            case .dropInvalid:
                appliedSet.insert(id)
                appliedIDs.append(id)
                didChangeApplied = true
            }
        }

        if didChangeApplied {
            if appliedIDs.count > 500 {
                appliedIDs = Array(appliedIDs.suffix(500))
            }
            saveJSON(appliedIDs, to: appliedIDsURL)
        }

        if remaining.isEmpty {
            try? FileManager.default.removeItem(at: inboxURL)
        } else if remaining.count != rawArray.count {
            saveJSON(remaining, to: inboxURL)
        }
    }

    private enum ApplyOutcome {
        case applied
        case deferUntilProjectsLoaded
        case dropInvalid
    }

    private func applyMutation(_ dict: [String: Any]) -> ApplyOutcome {
        guard let tool = dict["tool"] as? String else { return .dropInvalid }

        switch tool {
        case "update_project":
            guard let project = resolveProject(from: dict) else {
                return hasLoadedProjects ? .dropInvalid : .deferUntilProjectsLoaded
            }
            guard let fields = dict["fields"] as? [String: Any] else { return .dropInvalid }
            applyProjectFields(fields, to: project)
            return .applied

        case "add_todo":
            guard let project = resolveProject(from: dict) else {
                return hasLoadedProjects ? .dropInvalid : .deferUntilProjectsLoaded
            }
            guard let title = dict["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .dropInvalid
            }
            todoStore?.add(title, to: project)
            return .applied

        case "complete_todo":
            guard let project = resolveProject(from: dict) else {
                return hasLoadedProjects ? .dropInvalid : .deferUntilProjectsLoaded
            }
            guard let title = dict["title"] as? String else { return .dropInvalid }
            let completed = (dict["completed"] as? Bool) ?? true
            todoStore?.setCompleted(completed, matchingTitle: title, for: project)
            return .applied

        case "delete_todo":
            guard let project = resolveProject(from: dict) else {
                return hasLoadedProjects ? .dropInvalid : .deferUntilProjectsLoaded
            }
            guard let title = dict["title"] as? String else { return .dropInvalid }
            todoStore?.remove(matchingTitle: title, from: project)
            return .applied

        case "add_daily_focus":
            guard let title = dict["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return .dropInvalid
            }
            let hasProjectHint = (dict["relativePath"] as? String)?.isEmpty == false || (dict["projectName"] as? String)?.isEmpty == false
            let project = hasProjectHint ? resolveProject(from: dict) : nil
            if hasProjectHint && project == nil && !hasLoadedProjects {
                return .deferUntilProjectsLoaded
            }
            dailyFocusStore?.add(title, project: project)
            return .applied

        case "complete_daily_focus":
            guard let title = dict["title"] as? String else { return .dropInvalid }
            let completed = (dict["completed"] as? Bool) ?? true
            dailyFocusStore?.setCompleted(completed, matchingTitle: title)
            return .applied

        default:
            return .dropInvalid
        }
    }

    private func applyProjectFields(_ fields: [String: Any], to project: Project) {
        if let stageTitle = fields["stage"] as? String,
           let stage = ProjectStage.allCases.first(where: { $0.title == stageTitle }) {
            progressStore?.setStage(stage, for: project)
        }
        if let nextMove = fields["nextMove"] as? String {
            progressStore?.setNextMove(nextMove, for: project)
        }
        Self.applyCompletionPercent(from: fields, to: project, progressStore: progressStore)
        if let notes = fields["notes"] as? String {
            notesStore?.setNote(notes, for: project)
        }
        if let isFav = fields["isFavourite"] as? Bool {
            appStore?.setFavourite(isFav, for: project)
        }
        if fields.keys.contains("rating") {
            if fields["rating"] is NSNull {
                metadataStore?.setRating(nil, for: project)
            } else if let raw = fields["rating"] as? String, let rating = ProjectRating(rawValue: raw) {
                metadataStore?.setRating(rating, for: project)
            }
        }
        if fields.keys.contains("priority") {
            if fields["priority"] is NSNull {
                metadataStore?.setPriority(nil, for: project)
            } else if let raw = fields["priority"] as? String,
                      raw.uppercased().hasPrefix("P"),
                      let num = Int(raw.dropFirst()),
                      let priority = ProjectPriority(rawValue: num) {
                metadataStore?.setPriority(priority, for: project)
            } else if let num = fields["priority"] as? Int,
                      let priority = ProjectPriority(rawValue: num) {
                metadataStore?.setPriority(priority, for: project)
            }
        }
        if fields.keys.contains("clientName") {
            if fields["clientName"] is NSNull {
                metadataStore?.setClientName(nil, for: project)
            } else if let name = fields["clientName"] as? String {
                metadataStore?.setClientName(name, for: project)
            }
        }
        if fields.keys.contains("projectKind") {
            if fields["projectKind"] is NSNull {
                metadataStore?.setProjectKind(nil, for: project)
            } else if let raw = fields["projectKind"] as? String,
                      let kind = ProjectKind(rawValue: raw) {
                metadataStore?.setProjectKind(kind, for: project)
            }
        }
        if fields.keys.contains("targetDeadline") {
            if fields["targetDeadline"] is NSNull {
                metadataStore?.setTargetDeadline(nil, for: project)
            } else if let iso = fields["targetDeadline"] as? String,
                      let date = parseISODate(iso) {
                metadataStore?.setTargetDeadline(date, for: project)
            }
        }
        if fields.keys.contains("musicalKey") {
            if fields["musicalKey"] is NSNull {
                metadataStore?.setMusicalKey(nil, for: project)
            } else if let key = fields["musicalKey"] as? String {
                metadataStore?.setMusicalKey(key, for: project)
            }
        }
    }

    static func applyCompletionPercent(
        from fields: [String: Any],
        to project: Project,
        progressStore: ProjectProgressStore?
    ) {
        guard fields.keys.contains("completionPercent") else { return }
        if fields["completionPercent"] is NSNull {
            progressStore?.setCompletionPercent(nil, for: project)
        } else if let raw = fields["completionPercent"],
                  !(raw is Bool),
                  let pct = raw as? Int {
            progressStore?.setCompletionPercent(pct, for: project)
        }
    }

    private var hasLoadedProjects: Bool {
        !(appStore?.projects.isEmpty ?? true)
    }

    private func resolveProject(from dict: [String: Any]) -> Project? {
        guard let appStore else { return nil }
        let projects = appStore.projects
        guard !projects.isEmpty else { return nil }

        if let relPath = dict["relativePath"] as? String,
           !relPath.isEmpty,
           let rootPath = appStore.rootFolderURL?.standardizedFileURL.path {
            let expectedPath = URL(fileURLWithPath: rootPath)
                .appendingPathComponent(relPath, isDirectory: true)
                .standardizedFileURL.path
            if let exact = projects.first(where: { $0.folderURL.standardizedFileURL.path == expectedPath }) {
                return exact
            }
        }

        if let name = dict["projectName"] as? String, !name.isEmpty {
            if let exact = projects.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                return exact
            }
        }

        if let relPath = dict["relativePath"] as? String, !relPath.isEmpty {
            let suffix = "/" + relPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if let bySuffix = projects.first(where: { $0.folderURL.path.hasSuffix(suffix) }) {
                return bySuffix
            }
        }

        return nil
    }

    private func parseISODate(_ value: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: value) { return date }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    private func loadAppliedIDs() -> [String] {
        guard let data = try? Data(contentsOf: appliedIDsURL),
              let saved = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return saved
    }

    private func saveJSON(_ object: Any, to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted]) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }
}
