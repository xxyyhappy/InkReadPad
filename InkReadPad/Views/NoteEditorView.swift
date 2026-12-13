import SwiftUI

struct NoteEditorView: View {
    @ObservedObject var store: LibraryStore
    let item: LibraryItem

    @State private var strokes: [InkStroke] = []
    @State private var template = "blank"
    @State private var isPen = true
    @State private var colorHex = "#1F2937"
    @State private var lineWidth = 3.0

    @State private var saveWork: DispatchWorkItem?
    @State private var loaded = false

    struct TemplateOption: Identifiable {
        let key: String
        let label: String
        var id: String { key }
    }

    private let templates: [TemplateOption] = [
        TemplateOption(key: "blank", label: "空白"),
        TemplateOption(key: "lined", label: "横线"),
        TemplateOption(key: "grid", label: "方格")
    ]

    var body: some View {
        GeometryReader { geo in
            let paperWidth = max(280, min(geo.size.width - 36, 900))
            let paperHeight = paperWidth * 1.414

            VStack(spacing: 10) {
                toolbar
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                ScrollView(.vertical, showsIndicators: true) {
                    ZStack(alignment: .topLeading) {
                        PaperTemplateView(template: template)

                        PencilCanvas(
                            strokes: $strokes,
                            isPen: isPen,
                            colorHex: colorHex,
                            lineWidth: lineWidth
                        )
                    }
                    .frame(width: paperWidth, height: paperHeight)
                    .background(Color.white)
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .onAppear(perform: load)
        .onDisappear { saveStrokes() }
        .onChange(of: strokes) { _ in
            guard loaded else { return }
            scheduleSave()
        }
        .onChange(of: template) { newValue in
            guard loaded else { return }
            saveTemplate(newValue)
        }
    }

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Text(item.Name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                HStack(spacing: 6) {
                    Text("模板")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Picker("模板", selection: $template) {
                        ForEach(templates) { entry in
                            Text(entry.label).tag(entry.key)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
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

    private func load() {
        let meta = store.loadNoteMeta(item.Id)
        template = meta?.Template ?? "blank"
        strokes = store.loadNoteStrokes(item.Id).Strokes
        loaded = true
    }

    private func saveTemplate(_ value: String) {
        let meta = store.loadNoteMeta(item.Id)
            ?? NoteMeta(Id: item.Id, Name: item.Name, Template: value, ModifiedAt: Date())
        store.saveNoteMeta(NoteMeta(Id: item.Id, Name: meta.Name, Template: value, ModifiedAt: Date()))
        store.touch(id: item.Id)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { saveStrokes() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func saveStrokes() {
        saveWork?.cancel()
        guard loaded else { return }
        store.saveNoteStrokes(item.Id, PageInk(Strokes: strokes))
    }
}