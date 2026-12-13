import SwiftUI
import PencilKit

/// 模型笔迹 <-> PencilKit 绘图 的互转。
/// 模型是唯一数据源：点坐标全部归一化（0~1），因此换设备、换尺寸都不会错位。
enum DrawingCodec {

    static func drawing(from strokes: [InkStroke], size: CGSize) -> PKDrawing {
        guard size.width > 1, size.height > 1 else { return PKDrawing() }

        var pkStrokes: [PKStroke] = []
        for stroke in strokes {
            guard !stroke.Points.isEmpty else { continue }
            let color = UIColor(hex: stroke.Color) ?? UIColor(white: 0.12, alpha: 1)
            let ink = PKInkingTool(.pen, color: color, width: 1).ink
            let pointSize = max(1, stroke.Width * size.height / 1000)

            var controlPoints: [PKStrokePoint] = []
            controlPoints.reserveCapacity(stroke.Points.count)
            for (index, point) in stroke.Points.enumerated() {
                controlPoints.append(
                    PKStrokePoint(
                        location: CGPoint(
                            x: CGFloat(point.X) * size.width,
                            y: CGFloat(point.Y) * size.height
                        ),
                        timeOffset: TimeInterval(index) * 0.008,
                        size: CGSize(width: pointSize, height: pointSize),
                        opacity: 1,
                        force: CGFloat(min(max(point.P, 0.05), 1)),
                        azimuth: 0,
                        altitude: .pi / 2
                    )
                )
            }

            if controlPoints.count == 1 {
                controlPoints.append(controlPoints[0])
            }

            let path = PKStrokePath(controlPoints: controlPoints, creationDate: Date())
            pkStrokes.append(PKStroke(ink: ink, path: path))
        }

        return PKDrawing(strokes: pkStrokes)
    }

    static func strokes(from drawing: PKDrawing, size: CGSize) -> [InkStroke] {
        guard size.width > 1, size.height > 1 else { return [] }

        var result: [InkStroke] = []

        for stroke in drawing.strokes {
            let points = stroke.path
            guard points.count > 0 else { continue }

            // 采样，避免把上万点全部写进 JSON
            let step = max(1, points.count / 400)
            var sampled: [InkPoint] = []
            sampled.reserveCapacity(points.count / step + 1)

            for (offset, point) in points.enumerated() where offset % step == 0 {
                let x = Double(point.location.x / size.width)
                let y = Double(point.location.y / size.height)
                let pressure = Double(point.force)
                sampled.append(
                    InkPoint(
                        X: min(max(x, 0), 1),
                        Y: min(max(y, 0), 1),
                        P: pressure <= 0 ? 0.5 : min(max(pressure, 0.05), 1)
                    )
                )
            }

            if sampled.isEmpty { continue }

            let pointSize = points.first?.size.width ?? 3
            let strokeWidth = Double(pointSize) / Double(size.height) * 1000

            result.append(
                InkStroke(
                    Color: stroke.ink.color.hexString,
                    Width: max(0.5, min(strokeWidth, 60)),
                    Points: sampled
                )
            )
        }

        return result
    }
}

/// PencilKit 画布封装：透明层，叠在 PDF 页或纸张模板上
struct PencilCanvas: UIViewRepresentable {
    @Binding var strokes: [InkStroke]
    var isPen: Bool
    var colorHex: String
    var lineWidth: Double

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = InkPadCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.delegate = context.coordinator
        canvas.drawingPolicy = .anyInput
        canvas.alwaysBounceVertical = false
        canvas.alwaysBounceHorizontal = false
        canvas.tool = PKInkingTool(.pen, color: UIColor(hex: colorHex) ?? .black, width: 3)
        canvas.onLayout = { [weak canvas] in
            guard let canvas else { return }
            context.coordinator.syncIfNeeded(canvas)
        }
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self

        let width = max(1, lineWidth * canvas.bounds.height / 1000)
        if isPen {
            canvas.tool = PKInkingTool(.pen, color: UIColor(hex: colorHex) ?? .black, width: width)
        } else {
            canvas.tool = PKEraserTool(.vector)
        }

        // 外部数据变化（切页、撤销、清空）时才回灌，避免自身输入触发死循环
        context.coordinator.syncIfNeeded(canvas)
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PencilCanvas
        var isSyncing = false
        var lastPushed: [InkStroke] = []

        init(_ parent: PencilCanvas) {
            self.parent = parent
        }

        /// 画布尺寸就绪、且外部笔迹与已推送内容不一致时，重新灌入 PencilKit
        func syncIfNeeded(_ canvas: PKCanvasView) {
            guard canvas.bounds.width > 1, canvas.bounds.height > 1 else { return }
            guard lastPushed != parent.strokes else { return }

            isSyncing = true
            canvas.drawing = DrawingCodec.drawing(from: parent.strokes, size: canvas.bounds.size)
            lastPushed = parent.strokes
            isSyncing = false
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !isSyncing else { return }
            let model = DrawingCodec.strokes(from: canvasView.drawing, size: canvasView.bounds.size)
            lastPushed = model
            DispatchQueue.main.async {
                self.parent.strokes = model
            }
        }
    }
}

/// 尺寸变化时通知外部，避免画布在还没布局好时丢笔迹
final class InkPadCanvasView: PKCanvasView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

/// 纸张模板背景（空白 / 横线 / 方格）
struct PaperTemplateView: View {
    var template: String

    var body: some View {
        Canvas { context, size in
            let lineColor = Color(red: 0.86, green: 0.89, blue: 0.93)
            guard template != "blank" else { return }

            if template == "lined" {
                let gap = max(28, size.height / 26)
                var y = gap
                while y < size.height {
                    var path = Path()
                    path.move(to: CGPoint(x: 24, y: y))
                    path.addLine(to: CGPoint(x: size.width - 24, y: y))
                    context.stroke(path, with: .color(lineColor), lineWidth: 1)
                    y += gap
                }
            } else if template == "grid" {
                let gap = max(22, size.height / 36)
                var y = gap
                while y < size.height {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(path, with: .color(lineColor), lineWidth: 1)
                    y += gap
                }
                var x = gap
                while x < size.width {
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(path, with: .color(lineColor), lineWidth: 1)
                    x += gap
                }
            }
        }
        .background(Color.white)
    }
}

/// 工具条（画笔 / 橡皮 / 颜色 / 粗细 / 撤销 / 清空）
struct InkToolbar: View {
    @Binding var isPen: Bool
    @Binding var colorHex: String
    @Binding var lineWidth: Double
    var onUndo: () -> Void
    var onClear: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button {
                isPen = true
            } label: {
                Label("笔", systemImage: "pencil.tip")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(ToolButtonStyle(active: isPen))

            Button {
                isPen = false
            } label: {
                Label("橡皮", systemImage: "eraser")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(ToolButtonStyle(active: !isPen))

            Divider().frame(height: 20)

            HStack(spacing: 6) {
                ForEach(InkPalette.presets) { preset in
                    Button {
                        colorHex = preset.hex
                    } label: {
                        Circle()
                            .fill(Color(hex: preset.hex))
                            .frame(width: 18, height: 18)
                            .overlay(
                                Circle()
                                    .stroke(Color.primary.opacity(colorHex == preset.hex ? 0.7 : 0.12),
                                            lineWidth: colorHex == preset.hex ? 2 : 1)
                            )
                            .padding(2)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().frame(height: 20)

            HStack(spacing: 4) {
                Text("粗细").font(.caption).foregroundColor(.secondary)
                Slider(value: $lineWidth, in: 1...12, step: 0.5)
                    .frame(width: 90)
            }

            Spacer(minLength: 4)

            Button {
                onUndo()
            } label: {
                Label("撤销", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(ToolButtonStyle(active: false))

            Button {
                onClear()
            } label: {
                Label("清空", systemImage: "trash")
            }
            .buttonStyle(ToolButtonStyle(active: false))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ToolButtonStyle: ButtonStyle {
    var active: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundColor(active ? .white : .primary)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(active ? Color.accentColor : Color.primary.opacity(0.06))
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension Color {
    init(hex: String) {
        let ui = UIColor(hex: hex) ?? .black
        self.init(uiColor: ui)
    }
}