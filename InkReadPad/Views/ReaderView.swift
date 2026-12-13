import SwiftUI
import PDFKit

struct ReaderView: View {
    @ObservedObject var store: LibraryStore
    let item: LibraryItem

    @State private var document: PDFDocument?
    @State private var pageCount = 0
    @State private var pageIndex = 0
    @State private var pageImage: UIImage?
    @State private var annotation = AnnotationFile()
    @State private var strokes: [InkStroke] = []

    @State private var isPen = true
    @State private var colorHex = "#1F2937"
    @State private var lineWidth = 3.0

    @State private var saveWork: DispatchWorkItem?
    @State private var errorText: String?
    @State private var displayWidth: CGFloat = 0

    private var pageKey: String { String(pageIndex + 1) }

    var body: some View {
        GeometryReader { geo in
            let width = max(260, min(geo.size.width - 36, 1500))

            VStack(spacing: 10) {
                toolbar
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack {
                        if let image = pageImage {
                            ZStack(alignment: .topLeading) {
                                Image(uiImage: image)
                                    .resizable()
                                    .frame(width: image.size.width, height: image.size.height)

                                PencilCanvas(
                                    strokes: $strokes,
                                    isPen: isPen,
                                    colorHex: colorHex,
                                    lineWidth: lineWidth
                                )
                                .frame(width: image.size.width, height: image.size.height)
                            }
                            .background(Color.white)
                            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        } else {
                            ProgressView("正在渲染…")
                                .padding(.vertical, 120)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .background(Color(uiColor: .systemGroupedBackground))
            }
            .onAppear { displayWidth = width }
            .onChange(of: geo.size.width) { _ in displayWidth = width }
        }
        .onAppear(perform: openBook)
        .onDisappear { saveCurrentPage() }
        .onChange(of: pageIndex) { _ in
            loadStrokesForCurrentPage()
        }
        .onChange(of: strokes) { _ in
            scheduleSave()
        }
        .alert("打开失败", isPresented: Binding(
            get: { errorText != nil },
            set: { if !$0 { errorText = nil } }
        )) {
            Button("好", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
        .task(id: RenderKey(bookId: item.Id, page: pageIndex, width: Int(displayWidth))) {
            render(width: displayWidth)
        }
    }

    // MARK: - 工具条

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    go(to: pageIndex - 1)
                } label: {
                    Label("上一页", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)
                .disabled(pageIndex <= 0)

                Text(pageCount == 0 ? "未打开" : "第 \(pageIndex + 1) / \(pageCount) 页")
                    .font(.callout.monospacedDigit())
                    .foregroundColor(.secondary)

                Button {
                    go(to: pageIndex + 1)
                } label: {
                    Label("下一页", systemImage: "chevron.right")
                }
                .buttonStyle(.bordered)
                .disabled(pageIndex >= pageCount - 1)

                Spacer()

                Text(item.Name)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            InkToolbar(
                isPen: $isPen,
                colorHex: $colorHex,
                lineWidth: $lineWidth,
                onUndo: { if !strokes.isEmpty { strokes.removeLast() } },
                onClear: { strokes.removeAll() }
            )
        }
    }

    // MARK: - 数据

    private func openBook() {
        guard document == nil else { return }
        let url = store.bookURL(item.Id)
        guard let doc = PDFDocument(url: url) else {
            errorText = "无法打开这个 PDF 文件。"
            return
        }
        document = doc
        pageCount = doc.pageCount
        annotation = store.loadAnnotation(bookId: item.Id)
        loadStrokesForCurrentPage()
        if displayWidth > 10 {
            render(width: displayWidth)
        }
    }

    private func loadStrokesForCurrentPage() {
        strokes = annotation.Pages[pageKey]?.Strokes ?? []
    }

    private func go(to index: Int) {
        guard index >= 0, index < pageCount else { return }
        saveCurrentPage()
        pageIndex = index
    }

    private func render(width: CGFloat) {
        guard let document else { return }
        pageImage = PdfRender.image(document: document, pageIndex: pageIndex, width: width)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { saveCurrentPage() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func saveCurrentPage() {
        saveWork?.cancel()
        guard document != nil else { return }

        if strokes.isEmpty {
            annotation.Pages.removeValue(forKey: pageKey)
        } else {
            annotation.Pages[pageKey] = PageInk(Strokes: strokes)
        }
        store.saveAnnotation(bookId: item.Id, file: annotation)
    }
}

private struct RenderKey: Hashable {
    let bookId: String
    let page: Int
    let width: Int
}