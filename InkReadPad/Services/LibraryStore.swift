import Foundation

/// 本地资料库。目录结构与 Windows 端一致：
///   Documents/InkRead/books/{id}.pdf
///   Documents/InkRead/annotations/{id}.json
///   Documents/InkRead/notes/{id}/meta.json
///   Documents/InkRead/notes/{id}/strokes.json
///   Documents/InkRead/folders.json
/// 注意：这里刻意不加 @MainActor，避免 Swift 5 下视图里的私有方法调用被隔离检查拦下；
/// 所有调用点都在主线程（UI 事件 / 主 actor 的同步任务）。
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [LibraryItem] = []

    let root: URL
    private let fileManager = FileManager.default

    var booksDir: URL { root.appendingPathComponent("books", isDirectory: true) }
    var annotationsDir: URL { root.appendingPathComponent("annotations", isDirectory: true) }
    var notesDir: URL { root.appendingPathComponent("notes", isDirectory: true) }
    private var indexFile: URL { root.appendingPathComponent("folders.json") }
    private var tombstoneFile: URL { root.appendingPathComponent("deleted.json") }

    init() {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        root = documents.appendingPathComponent("InkRead", isDirectory: true)
        createDirectories()
        loadIndex()
    }

    private func createDirectories() {
        for directory in [root, booksDir, annotationsDir, notesDir] {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    // MARK: - 索引

    func loadIndex() {
        guard let data = try? Data(contentsOf: indexFile),
              let decoded = try? AppJSON.decoder.decode([LibraryItem].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    private func saveIndex() {
        guard let data = try? AppJSON.encoder.encode(items) else { return }
        try? data.write(to: indexFile, options: .atomic)
    }

    func item(id: String) -> LibraryItem? {
        items.first { $0.Id == id }
    }

    // MARK: - 新建 / 导入 / 重命名 / 删除

    @discardableResult
    func addFolder(name: String, parentId: String?) -> LibraryItem {
        let item = LibraryItem(Name: name, ParentId: parentId, Type: .Folder)
        items.append(item)
        saveIndex()
        return item
    }

    @discardableResult
    func importBook(from url: URL, parentId: String?) throws -> LibraryItem {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let item = LibraryItem(Name: url.lastPathComponent, ParentId: parentId, Type: .Book)
        try fileManager.copyItem(at: url, to: bookURL(item.Id))
        items.append(item)
        saveIndex()
        return item
    }

    @discardableResult
    func createNote(name: String, template: String = "blank", parentId: String?) -> LibraryItem {
        let item = LibraryItem(Name: name, ParentId: parentId, Type: .Note)
        try? fileManager.createDirectory(at: noteDir(item.Id), withIntermediateDirectories: true)
        saveNoteMeta(NoteMeta(Id: item.Id, Name: name, Template: template, ModifiedAt: Date()))
        saveNoteStrokes(item.Id, PageInk())
        items.append(item)
        saveIndex()
        return item
    }

    func rename(id: String, to name: String) {
        guard let index = items.firstIndex(where: { $0.Id == id }) else { return }
        items[index].Name = name
        items[index].ModifiedAt = Date()
        if items[index].itemType == .Note, var meta = loadNoteMeta(id) {
            meta.Name = name
            saveNoteMeta(meta)
        }
        saveIndex()
    }

    func delete(id: String) {
        guard let item = item(id: id) else { return }

        if item.itemType == .Book {
            try? fileManager.removeItem(at: bookURL(id))
            try? fileManager.removeItem(at: annotationURL(id))
        } else if item.itemType == .Note {
            try? fileManager.removeItem(at: noteDir(id))
        }

        let children = items.filter { $0.ParentId == id }
        for child in children { delete(id: child.Id) }

        items.removeAll { $0.Id == id }
        addTombstone(id)
        saveIndex()
    }

    // MARK: - 同步支撑

    func replaceItems(_ newItems: [LibraryItem]) {
        items = newItems
        saveIndex()
    }

    func tombstones() -> [Tombstone] {
        guard let data = try? Data(contentsOf: tombstoneFile),
              let list = try? AppJSON.decoder.decode([Tombstone].self, from: data) else { return [] }
        return list
    }

    func saveTombstones(_ list: [Tombstone]) {
        guard let data = try? AppJSON.encoder.encode(list) else { return }
        try? data.write(to: tombstoneFile, options: .atomic)
    }

    /// 记一条墓碑，超过 60 天的自动清理
    func addTombstone(_ id: String) {
        var list = tombstones().filter { $0.Id != id && Date().timeIntervalSince($0.DeletedAt) < 60 * 24 * 3600 }
        list.append(Tombstone(Id: id, DeletedAt: Date()))
        saveTombstones(list)
    }

    func touch(id: String) {
        guard let index = items.firstIndex(where: { $0.Id == id }) else { return }
        items[index].ModifiedAt = Date()
    }

    // MARK: - 路径

    func bookURL(_ id: String) -> URL { booksDir.appendingPathComponent("\(id).pdf") }
    func annotationURL(_ id: String) -> URL { annotationsDir.appendingPathComponent("\(id).json") }
    func noteDir(_ id: String) -> URL { notesDir.appendingPathComponent(id, isDirectory: true) }

    // MARK: - 批注

    func loadAnnotation(bookId: String) -> AnnotationFile {
        guard let data = try? Data(contentsOf: annotationURL(bookId)),
              let file = try? AppJSON.decoder.decode(AnnotationFile.self, from: data) else {
            return AnnotationFile()
        }
        return file
    }

    func saveAnnotation(bookId: String, file: AnnotationFile) {
        guard let data = try? AppJSON.encoder.encode(file) else { return }
        try? data.write(to: annotationURL(bookId), options: .atomic)
        touch(id: bookId)
    }

    // MARK: - 自由笔记

    func loadNoteMeta(_ id: String) -> NoteMeta? {
        let url = noteDir(id).appendingPathComponent("meta.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? AppJSON.decoder.decode(NoteMeta.self, from: data)
    }

    func saveNoteMeta(_ meta: NoteMeta) {
        try? fileManager.createDirectory(at: noteDir(meta.Id), withIntermediateDirectories: true)
        guard let data = try? AppJSON.encoder.encode(meta) else { return }
        try? data.write(to: noteDir(meta.Id).appendingPathComponent("meta.json"), options: .atomic)
    }

    func loadNoteStrokes(_ id: String) -> PageInk {
        let url = noteDir(id).appendingPathComponent("strokes.json")
        guard let data = try? Data(contentsOf: url),
              let page = try? AppJSON.decoder.decode(PageInk.self, from: data) else {
            return PageInk()
        }
        return page
    }

    func saveNoteStrokes(_ id: String, _ page: PageInk) {
        try? fileManager.createDirectory(at: noteDir(id), withIntermediateDirectories: true)
        guard let data = try? AppJSON.encoder.encode(page) else { return }
        try? data.write(to: noteDir(id).appendingPathComponent("strokes.json"), options: .atomic)
        touch(id: id)
    }

    // MARK: - 列表辅助

    struct FlatEntry: Identifiable {
        let item: LibraryItem
        let depth: Int
        var id: String { item.Id }
    }

    /// 把树形结构拍平成带缩进层级的顺序列表
    func flattened() -> [FlatEntry] {
        var result: [FlatEntry] = []

        func walk(parentId: String?, depth: Int) {
            let children = items
                .filter { $0.ParentId == parentId }
                .sorted {
                    if $0.itemType == .Folder && $1.itemType != .Folder { return true }
                    if $0.itemType != .Folder && $1.itemType == .Folder { return false }
                    return $0.Name.localizedStandardCompare($1.Name) == .orderedAscending
                }
            for child in children {
                result.append(FlatEntry(item: child, depth: depth))
                if child.itemType == .Folder { walk(parentId: child.Id, depth: depth + 1) }
            }
        }

        walk(parentId: nil, depth: 0)
        return result
    }
}