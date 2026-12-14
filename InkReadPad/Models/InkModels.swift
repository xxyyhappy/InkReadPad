import Foundation

// MARK: - 与 Windows 端完全一致的数据模型
// JSON 的键名保持 PascalCase，字段顺序无关，方便两端互读。

struct InkPoint: Codable, Equatable {
    var X: Double
    var Y: Double
    var P: Double
}

struct InkStroke: Codable, Equatable {
    /// "#1F2937" 形式，与 Windows 端一致
    var Color: String
    /// 以「画布高度 1000」为基准的笔宽
    var Width: Double
    var Points: [InkPoint]
}

struct PageInk: Codable, Equatable {
    var Strokes: [InkStroke] = []
}

struct AnnotationFile: Codable, Equatable {
    var Pages: [String: PageInk] = [:]

    init() {}

    enum CodingKeys: String, CodingKey {
        case Pages
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        Pages = try container.decodeIfPresent([String: PageInk].self, forKey: .Pages) ?? [:]
    }
}

enum LibraryItemType: String, Codable {
    case Folder
    case Book
    case Note
}

struct LibraryItem: Codable, Identifiable, Equatable {
    var Id: String
    var Name: String
    var ParentId: String?
    /// Swift 不允许成员名为 `Type`，用 CodingKeys 映射回 JSON 的 "Type"，保持与 Windows 端一致
    var itemType: LibraryItemType
    var ModifiedAt: Date

    var id: String { Id }

    enum CodingKeys: String, CodingKey {
        case Id, Name, ParentId, ModifiedAt
        case itemType = "Type"
    }

    init(Id: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
         Name: String,
         ParentId: String? = nil,
         Type: LibraryItemType,
         ModifiedAt: Date = Date()) {
        self.Id = Id
        self.Name = Name
        self.ParentId = ParentId
        self.itemType = Type
        self.ModifiedAt = ModifiedAt
    }
}

struct NoteMeta: Codable {
    var Id: String
    var Name: String
    var Template: String   // blank / lined / grid
    var ModifiedAt: Date
}

/// 删除墓碑：本地删掉一项后记一笔，同步时让对端也删掉，避免被重新拉回来。
struct Tombstone: Codable, Equatable {
    var Id: String
    var DeletedAt: Date
}

// MARK: - JSON 编解码（兼容 .NET 的时间格式）

enum AppJSON {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ISO8601.string(from: date))
        }
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = ISO8601.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "无法解析时间：\(text)")
            }
            return date
        }
        return decoder
    }()
}

enum ISO8601 {
    private static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func string(from date: Date) -> String {
        withFraction.string(from: date)
    }

    static func date(from text: String) -> Date? {
        if let date = withFraction.date(from: text) { return date }
        if let date = plain.date(from: text) { return date }
        // .NET 可能输出 7 位小数，ISO8601DateFormatter 只认 3 位，这里截断后重试
        if let dotIndex = text.firstIndex(of: "."),
           let zoneIndex = text[dotIndex...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let head = String(text[..<dotIndex])
            let fraction = String(text[text.index(after: dotIndex)..<zoneIndex])
            let trimmed = String(fraction.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            let tail = String(text[zoneIndex...])
            if let date = withFraction.date(from: "\(head).\(trimmed)\(tail)") {
                return date
            }
        }
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSSZZZZZ"
        return fallback.date(from: text)
    }
}