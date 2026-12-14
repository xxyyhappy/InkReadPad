import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @ObservedObject var store: LibraryStore
    @Binding var selectedId: String?

    @State private var showNewFolder = false
    @State private var showNewNote = false
    @State private var newName = ""
    @State private var showImporter = false
    @State private var renameTarget: LibraryItem?
    @State private var deleteTarget: LibraryItem?
    @State private var showSync = false
    @State private var errorMessage: String?

    private var parentId: String? {
        guard let selectedId, store.item(id: selectedId)?.itemType == .Folder else { return nil }
        return selectedId
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 8)

            if store.items.isEmpty {
                VStack(spacing: 8) {
                    Text("资料库是空的")
                        .font(.callout)
                        .foregroundColor(.secondary)
                    Text("点上方「导入 PDF」开始，或新建一个手写笔记。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20)
                .padding(.top, 30)
                Spacer()
            } else {
                List(selection: $selectedId) {
                    ForEach(store.flattened()) { entry in
                        row(for: entry.item, depth: entry.depth)
                            .tag(entry.item.Id)
                            .contextMenu {
                                Button {
                                    renameTarget = entry.item
                                    newName = entry.item.Name
                                } label: {
                                    Label("重命名", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    deleteTarget = entry.item
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                    }
                }
                .listStyle(.sidebar)
            }

            footer
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .onAppear { seedIfNeeded() }
        .sheet(isPresented: $showSync) {
            SyncView(store: store)
        }
        // 新建文件夹
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("文件夹名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                let folder = store.addFolder(name: name, parentId: parentId)
                selectedId = folder.Id
            }
        }
        // 新建笔记
        .alert("新建手写笔记", isPresented: $showNewNote) {
            TextField("笔记名称", text: $newName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                let note = store.createNote(name: name, parentId: parentId)
                selectedId = note.Id
            }
        }
        // 重命名
        .alert("重命名", isPresented: Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )) {
            TextField("新名称", text: $newName)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("保存") {
                if let target = renameTarget {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { store.rename(id: target.Id, to: name) }
                }
                renameTarget = nil
            }
        }
        // 删除确认
        .confirmationDialog(
            "删除「\(deleteTarget?.Name ?? "")」？",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                if let target = deleteTarget {
                    if selectedId == target.Id { selectedId = nil }
                    store.delete(id: target.Id)
                }
                deleteTarget = nil
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("文件夹会连同里面的内容一起删除，操作不可撤销。")
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let book = try store.importBook(from: url, parentId: parentId)
                    selectedId = book.Id
                } catch {
                    errorMessage = "导入失败：\(error.localizedDescription)"
                }
            case .failure(let error):
                errorMessage = "导入失败：\(error.localizedDescription)"
            }
        }
        .alert("出错了", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("资料库")
                .font(.title2.bold())
            Text("书籍与手写笔记都保存在本机")
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 6) {
                Button {
                    newName = ""
                    showNewFolder = true
                } label: {
                    Label("文件夹", systemImage: "folder.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)

                Button {
                    newName = defaultNoteName()
                    showNewNote = true
                } label: {
                    Label("笔记", systemImage: "square.and.pencil")
                        .font(.caption)
                }
                .buttonStyle(.bordered)

                Button {
                    showImporter = true
                } label: {
                    Label("导入 PDF", systemImage: "doc.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showSync = true
                } label: {
                    Label("同步", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("数据目录：App 沙盒 / Documents / InkRead")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
            Text("点「同步」可与电脑互相传书和笔迹。")
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func row(for item: LibraryItem, depth: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon(for: item.itemType))
                .foregroundColor(tint(for: item.itemType))
                .font(.system(size: 13))
            Text(item.Name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, CGFloat(depth) * 14)
    }

    private func icon(for type: LibraryItemType) -> String {
        switch type {
        case .Folder: return "folder.fill"
        case .Book: return "book.closed.fill"
        case .Note: return "square.and.pencil"
        }
    }

    private func tint(for type: LibraryItemType) -> Color {
        switch type {
        case .Folder: return .orange
        case .Book: return .red
        case .Note: return .blue
        }
    }

    private func defaultNoteName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HHmm"
        return "新笔记 \(formatter.string(from: Date()))"
    }

    /// 首次启动塞一个示范笔记，方便直接上手
    private func seedIfNeeded() {
        guard store.items.isEmpty,
              UserDefaults.standard.bool(forKey: "InkReadPad.seeded") == false else { return }
        UserDefaults.standard.set(true, forKey: "InkReadPad.seeded")
        store.createNote(name: "康奈尔笔记示例", template: "lined", parentId: nil)
    }
}