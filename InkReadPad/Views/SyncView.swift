import SwiftUI

/// 局域网同步面板：填 Windows 端显示的地址和 4 位配对码，点同步。
/// 标 @MainActor 是因为要构造 MainActor 隔离的 SyncClient，并直接改 @State。
@MainActor
struct SyncView: View {
    @ObservedObject var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage("InkReadPad.sync.address") private var address = ""
    @AppStorage("InkReadPad.sync.code") private var code = ""

    @State private var running = false
    @State private var logs: [String] = []
    @State private var errorText: String?
    @State private var resultText: String?

    private var canRun: Bool {
        !running && !address.trimmingCharacters(in: .whitespaces).isEmpty && !code.isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("在 Windows 端 InkRead 点左侧「同步」，就能看到地址和配对码。两台设备连同一个 Wi-Fi。")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 10) {
                    labeled("电脑地址") {
                        TextField("192.168.1.10:8790", text: $address)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .textFieldStyle(.roundedBorder)
                    }
                    labeled("配对码") {
                        TextField("4 位数字", text: $code)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 160)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        Task { await run() }
                    } label: {
                        if running {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("同步中…")
                            }
                        } else {
                            Label("开始同步", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canRun)

                    if let resultText {
                        Text(resultText)
                            .font(.callout)
                            .foregroundColor(.green)
                    }
                }

                if let errorText {
                    Text(errorText)
                        .font(.callout)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("同步日志").font(.caption.bold()).foregroundColor(.secondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(logs.indices, id: \.self) { index in
                                Text(logs[index])
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if logs.isEmpty {
                                Text("还没有开始同步")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 140, maxHeight: 240)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                }

                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle("局域网同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundColor(.secondary)
            content()
        }
    }

    private func run() async {
        running = true
        errorText = nil
        resultText = nil
        logs = ["正在连接 \(address)…"]

        do {
            let client = try SyncClient(store: store, address: address, code: code)
            client.onLog = { line in logs.append(line) }
            let report = try await client.run()
            logs = report.logs
            resultText = report.summary
        } catch {
            errorText = error.localizedDescription
            logs.append("失败：\(error.localizedDescription)")
        }

        running = false
    }
}