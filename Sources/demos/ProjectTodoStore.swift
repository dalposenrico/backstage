import Foundation

struct ProjectTodo: Codable, Identifiable, Hashable {
    let id: UUID
    var title: String
    var isCompleted: Bool
    let createdAt: Date

    init(id: UUID = UUID(), title: String, isCompleted: Bool = false, createdAt: Date = Date()) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.createdAt = createdAt
    }
}

@MainActor
final class ProjectTodoStore: ObservableObject {
    @Published private var values: [String: [ProjectTodo]] = [:]
    private let fileURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = support.appendingPathComponent("Backstage", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("project-todos.json")
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([String: [ProjectTodo]].self, from: data) {
            values = saved
        }
    }

    func todos(for project: Project) -> [ProjectTodo] {
        values[project.folderURL.path] ?? []
    }

    func openTodos(for project: Project) -> [ProjectTodo] {
        todos(for: project).filter { !$0.isCompleted }
    }

    func add(_ title: String, to project: Project) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        values[project.folderURL.path, default: []].append(ProjectTodo(title: trimmed))
        save()
    }

    func toggle(_ todo: ProjectTodo, for project: Project) {
        guard let index = values[project.folderURL.path]?.firstIndex(where: { $0.id == todo.id }) else { return }
        values[project.folderURL.path]?[index].isCompleted.toggle()
        save()
    }

    func setCompleted(_ isCompleted: Bool, matchingTitle title: String, for project: Project) {
        let key = project.folderURL.path
        guard let list = values[key],
              let index = Self.matchingIndex(in: list, title: title) else { return }
        values[key]?[index].isCompleted = isCompleted
        save()
    }

    func remove(_ todo: ProjectTodo, from project: Project) {
        values[project.folderURL.path]?.removeAll { $0.id == todo.id }
        save()
    }

    func remove(matchingTitle title: String, from project: Project) {
        let key = project.folderURL.path
        guard let list = values[key],
              let index = Self.matchingIndex(in: list, title: title) else { return }
        values[key]?.remove(at: index)
        save()
    }

    private static func matchingIndex(in items: [ProjectTodo], title: String) -> Int? {
        let needle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return nil }
        if let exact = items.firstIndex(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == needle }) {
            return exact
        }
        return items.firstIndex(where: { $0.title.lowercased().contains(needle) })
    }

    func migratePath(from oldPath: String, to newPath: String) {
        guard let items = values.removeValue(forKey: oldPath) else { return }
        values[newPath] = items
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(values) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
