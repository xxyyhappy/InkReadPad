import SwiftUI

struct RootView: View {
    @StateObject private var store = LibraryStore()
    @State private var selectedId: String?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var selectedItem: LibraryItem? {
        guard let selectedId else { return nil }
        return store.item(id: selectedId)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(store: store, selectedId: $selectedId)
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private var detail: some View {
        if let item = selectedItem {
            switch item.itemType {
            case .Book:
                ReaderView(store: store, item: item)
                    .id(item.Id)
            case .Note:
                NoteEditorView(store: store, item: item)
                    .id(item.Id)
            case .Folder:
                FolderPlaceholder(name: item.Name)
            }
        } else {
            EmptyStateView()
        }
    }
}

private struct EmptyStateView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "book.pages")
                .font(.system(size: 46))
                .foregroundColor(.secondary)
            Text("选择左侧的书籍或笔记")
                .font(.headline)
            Text("导入 PDF 后可以直接在书页上手写批注；新建笔记可以自由书写。")
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct FolderPlaceholder: View {
    let name: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "folder")
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            Text(name).font(.headline)
            Text("文件夹里的书籍和笔记显示在左侧，选中即可打开。")
                .font(.callout)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}