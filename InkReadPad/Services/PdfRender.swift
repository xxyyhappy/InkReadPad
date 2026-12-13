import UIKit
import PDFKit

/// PDF 页渲染（用 UIImage 显示，画布与图片同尺寸，批注按相对坐标叠加不会错位）
enum PdfRender {
    static func pageCount(_ url: URL) -> Int {
        PDFDocument(url: url)?.pageCount ?? 0
    }

    static func aspect(_ url: URL, pageIndex: Int) -> CGFloat {
        guard let document = PDFDocument(url: url), let page = document.page(at: pageIndex) else { return 1.414 }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0 else { return 1.414 }
        return bounds.height / bounds.width
    }

    static func image(document: PDFDocument, pageIndex: Int, width: CGFloat) -> UIImage? {
        guard width > 10, let page = document.page(at: pageIndex) else { return nil }

        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let scale = width / bounds.width
        let size = CGSize(width: width, height: bounds.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = UIScreen.main.scale
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let cg = context.cgContext
            cg.saveGState()
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: cg)
            cg.restoreGState()
        }
    }
}

/// 颜色工具：模型里统一存 "#RRGGBB"
extension UIColor {
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 8 { text.removeFirst(2) } // 兼容 #AARRGGBB
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }

        self.init(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    var hexString: String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return "#1F2937" }
        return String(
            format: "#%02X%02X%02X",
            Int((red * 255).rounded()),
            Int((green * 255).rounded()),
            Int((blue * 255).rounded())
        )
    }
}

enum InkPalette {
    struct Entry: Identifiable {
        let name: String
        let hex: String
        var id: String { hex }
    }

    static let presets: [Entry] = [
        Entry(name: "黑", hex: "#1F2937"),
        Entry(name: "红", hex: "#D92D20"),
        Entry(name: "蓝", hex: "#1570EF"),
        Entry(name: "绿", hex: "#039855"),
        Entry(name: "橙", hex: "#DC6803")
    ]
}