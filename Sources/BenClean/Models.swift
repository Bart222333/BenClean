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
        case .trash: return "清空本机废纸篓中不再需要的项目（跳过网络挂载卷）"
        case .xcode: return "DerivedData、归档、设备支持与模拟器数据"
        case .installers: return "下载目录中的 DMG / PKG 安装文件（清理时移入废纸篓）"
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

    /// 该分类清理时是否优先移入废纸篓（给用户留后悔药）
    var preferTrashOnClean: Bool {
        switch self {
        case .installers: return true
        case .systemCaches, .logs, .trash, .xcode: return false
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
    /// true 表示仅清空该目录内部子项、保留外层目录壳（用于 DerivedData 等容器目录）
    let cleanContentsOnly: Bool
    /// 高危/谨慎清理提示文案（非 nil 时界面高亮提醒）
    let cautionNote: String?
    var isSelected: Bool

    init(url: URL,
         category: JunkCategoryID,
         name: String,
         size: Int64,
         isDirectory: Bool,
         isSelected: Bool = true,
         cleanContentsOnly: Bool = false,
         cautionNote: String? = nil) {
        self.url = url
        self.category = category
        self.name = name
        self.size = size
        self.isDirectory = isDirectory
        self.isSelected = isSelected
        self.cleanContentsOnly = cleanContentsOnly
        self.cautionNote = cautionNote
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
    var selectedSize: Int64 { items.reduce(0) { $0 + ($1.isSelected ? $1.size : 0) } }
    var selectedItems: [JunkItem] { items.filter { $0.isSelected } }
}

struct JunkScanProgress {
    var category: JunkCategoryID
    var categoryIndex: Int
    var totalCategories: Int
    var foundItems: Int
}

// ===== 卸载模型 =====

/// 已安装应用条目（属性读写统一在主线程同步，避免 UI 刷新数据竞争）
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
    /// true = Bundle ID 精确/段边界命中；false = 显示名词边界命中（疑似关联，默认不勾选）
    let isHighConfidence: Bool
    var isSelected: Bool

    init(url: URL,
         name: String,
         size: Int64,
         kindDescription: String,
         isHighConfidence: Bool = true) {
        self.url = url
        self.name = name
        self.size = size
        self.kindDescription = kindDescription
        self.isHighConfidence = isHighConfidence
        self.isSelected = isHighConfidence
    }
}

// ===== 通用工具 =====

enum SizeUtil {
    /// 递归计算目录/文件实际物理磁盘占用（优先 allocated size 防稀疏文件虚报，去重多硬链接 inode，不跟随符号链接目录）
    static func sizeOf(_ url: URL) -> Int64 {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey,
            .linkCountKey,
            .fileResourceIdentifierKey
        ]

        guard let rootVals = try? url.resourceValues(forKeys: keys) else { return 0 }
        if rootVals.isSymbolicLink == true { return 0 }
        if rootVals.isDirectory != true {
            return physicalFileBytes(rootVals)
        }

        var total: Int64 = 0
        var seenHardLinkIDs = Set<AnyHashable>()
        guard let en = fm.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        for case let f as URL in en {
            guard let v = try? f.resourceValues(forKeys: keys) else { continue }
            if v.isSymbolicLink == true { continue }
            guard v.isRegularFile == true else { continue }
            // 多硬链接文件按 fileResourceIdentifier 去重，避免同一物理块重复计费
            if let links = v.linkCount, links > 1,
               let rid = v.fileResourceIdentifier as? AnyHashable {
                if !seenHardLinkIDs.insert(rid).inserted { continue }
            }
            total += physicalFileBytes(v)
        }
        return total
    }

    private static func physicalFileBytes(_ v: URLResourceValues) -> Int64 {
        if let allocated = v.totalFileAllocatedSize ?? v.fileAllocatedSize {
            return Int64(allocated)
        }
        return Int64(v.fileSize ?? 0)
    }
}
