import AppKit

// ===== 垃圾清理模型 =====

enum JunkCategoryID: String, CaseIterable {
    case systemCaches
    case logs
    case trash
    case xcode
    case installers

    var title: String {
        switch self {
        case .systemCaches: return "系统缓存"
        case .logs: return "日志文件"
        case .trash: return "废纸篓"
        case .xcode: return "Xcode 垃圾"
        case .installers: return "安装包"
        }
    }

    var subtitle: String {
        switch self {
        case .systemCaches: return "清理占用存储空间的系统与用户缓存文件"
        case .logs: return "搜寻占用存储空间的冗余日志文件"
        case .trash: return "清空废纸篓中不再需要的项目（含各挂载卷）"
        case .xcode: return "DerivedData、归档、设备支持与模拟器缓存"
        case .installers: return "下载目录中的 DMG / PKG 安装文件"
        }
    }

    var symbolName: String {
        switch self {
        case .systemCaches: return "internaldrive"
        case .logs: return "doc.text"
        case .trash: return "trash"
        case .xcode: return "hammer"
        case .installers: return "arrow.down.app"
        }
    }
}

/// 单条垃圾条目（一个文件或目录）
final class JunkItem {
    let url: URL
    let category: JunkCategoryID
    let name: String
    let size: Int64
    let isDirectory: Bool
    var isSelected: Bool = true

    init(url: URL, category: JunkCategoryID, name: String, size: Int64, isDirectory: Bool) {
        self.url = url
        self.category = category
        self.name = name
        self.size = size
        self.isDirectory = isDirectory
    }
}

/// 一个分类的扫描结果
final class JunkGroup {
    let category: JunkCategoryID
    var items: [JunkItem] = []

    init(category: JunkCategoryID) {
        self.category = category
    }

    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedItems: [JunkItem] { items.filter { $0.isSelected } }
}

struct JunkScanProgress {
    var category: JunkCategoryID
    var categoryIndex: Int
    var totalCategories: Int
    var foundItems: Int
}

// ===== 卸载模型 =====

/// 已安装应用条目
final class AppEntry {
    let url: URL
    let bundleID: String
    let displayName: String
    let version: String
    let isSystem: Bool
    /// nil = 大小尚未计算完成
    var sizeBytes: Int64?
    var icon: NSImage?

    init(url: URL, bundleID: String, displayName: String, version: String, isSystem: Bool) {
        self.url = url
        self.bundleID = bundleID
        self.displayName = displayName
        self.version = version
        self.isSystem = isSystem
    }
}

/// 卸载时找到的残留/关联文件
final class LeftoverItem {
    let url: URL
    let name: String
    let size: Int64
    let kindDescription: String
    var isSelected: Bool = true

    init(url: URL, name: String, size: Int64, kindDescription: String) {
        self.url = url
        self.name = name
        self.size = size
        self.kindDescription = kindDescription
    }
}

// ===== 通用工具 =====

enum SizeUtil {
    /// 递归计算目录/文件占用大小（不跟随符号链接目录）
    static func sizeOf(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let v = try? url.resourceValues(forKeys: [.fileSizeKey])
            return Int64(v?.fileSize ?? 0)
        }
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        guard let en = fm.enumerator(at: url, includingPropertiesForKeys: keys,
                                     errorHandler: { _, _ in true }) else { return 0 }
        for case let f as URL in en {
            let v = try? f.resourceValues(forKeys: Set(keys))
            if v?.isRegularFile == true {
                total += Int64(v?.fileSize ?? 0)
            }
        }
        return total
    }
}
