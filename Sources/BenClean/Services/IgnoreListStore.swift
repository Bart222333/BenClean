import Foundation

/// 持久化忽略列表（白名单）管理：
/// 1. 内置本机自动化脚本/日志保护（永不误清 `com.antigravity.*`、`com.macmini.*`、`com.user.*`、`mount_nas` 等）；
/// 2. 用户自定义规则持久化至 `~/Library/Application Support/local.bart222.BenClean/ignore.json`，支持按完整路径、精确名称或名称前缀跳过。
final class IgnoreListStore {
    static let shared = IgnoreListStore()

    struct Rule: Codable, Equatable {
        enum Kind: String, Codable {
            case exactPath
            case namePrefix
            case exactName

            var displayTitle: String {
                switch self {
                case .exactPath: return "路径"
                case .namePrefix: return "前缀"
                case .exactName: return "名称"
                }
            }
        }

        let kind: Kind
        let value: String
        let addedAt: Date?

        var id: String { "\(kind.rawValue):\(value.lowercased())" }

        init(kind: Kind, value: String, addedAt: Date? = Date()) {
            self.kind = kind
            self.value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            self.addedAt = addedAt
        }
    }

    private struct StoragePayload: Codable {
        var version: Int = 1
        var rules: [Rule] = []
    }

    /// 默认内置保护的自动化脚本/任务前缀（大小写不敏感，命中文件名或目录名即跳过）
    static let builtInAutomationPrefixes: [String] = [
        "com.antigravity.",
        "com.macmini.",
        "com.user.",
        "mount_nas",
        "mount-nas",
        "antigravity-nas-backup",
        "sync-antigravity",
        "docker-nas-wait",
        "disable-ipv6-tempaddr"
    ]

    private let lock = NSLock()
    private let fm = FileManager.default
    private let storageURL: URL
    private var rules: [Rule] = []

    init(storageURL: URL? = nil) {
        if let custom = storageURL {
            self.storageURL = custom
        } else {
            let appSupport = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/local.bart222.BenClean", isDirectory: true)
            self.storageURL = appSupport.appendingPathComponent("ignore.json")
        }
        loadFromDisk()
    }

    var configFileURL: URL { storageURL }

    var userRules: [Rule] {
        lock.lock()
        defer { lock.unlock() }
        return rules
    }

    static func isBuiltInProtectedName(_ rawName: String) -> Bool {
        let lower = rawName.lowercased()
        return builtInAutomationPrefixes.contains { lower.hasPrefix($0) }
    }

    /// 判断路径是否为过宽的系统或用户根目录（禁止加入 exactPath 白名单导致扫描大面积失效）
    static func isOverlyBroadPath(_ rawPath: String) -> Bool {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let std = URL(fileURLWithPath: trimmed).standardizedFileURL.path.lowercased()
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL.path.lowercased()
        let homeLibrary = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true).standardizedFileURL.path.lowercased()
        let homeApps = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Applications", isDirectory: true).standardizedFileURL.path.lowercased()

        let blocked: Set<String> = [
            "/",
            "/users",
            home,
            "/applications",
            homeApps,
            "/system",
            "/library",
            homeLibrary,
            "/volumes",
            "/private",
            "/var",
            "/private/var",
            "/tmp",
            "/private/tmp"
        ]
        return blocked.contains(std)
    }

    /// 判断给定 URL 是否应被忽略（内置自动化保护 + 用户自定义规则）
    func shouldIgnore(url: URL) -> Bool {
        let stdPath = url.standardizedFileURL.path
        let rawName = url.lastPathComponent
        if Self.isBuiltInProtectedName(rawName) {
            return true
        }

        let nameLC = rawName.lowercased()
        let pathLC = stdPath.lowercased()

        lock.lock()
        let snapshot = rules
        lock.unlock()

        for rule in snapshot {
            let val = rule.value
            guard !val.isEmpty else { continue }
            switch rule.kind {
            case .exactPath:
                let target = URL(fileURLWithPath: val).standardizedFileURL.path.lowercased()
                if pathLC == target || pathLC.hasPrefix(target + "/") {
                    return true
                }
            case .exactName:
                if nameLC == val.lowercased() {
                    return true
                }
            case .namePrefix:
                if nameLC.hasPrefix(val.lowercased()) {
                    return true
                }
            }
        }
        return false
    }

    @discardableResult
    func addRule(_ rule: Rule) -> Bool {
        let trimmed = rule.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let normalized = Rule(kind: rule.kind, value: trimmed, addedAt: rule.addedAt ?? Date())

        lock.lock()
        if rules.contains(where: { $0.id == normalized.id }) {
            lock.unlock()
            return false
        }
        rules.append(normalized)
        let snapshot = rules
        lock.unlock()

        saveToDisk(snapshot)
        return true
    }

    func removeRule(id: String) {
        lock.lock()
        let before = rules.count
        rules.removeAll { $0.id == id }
        let changed = rules.count != before
        let snapshot = rules
        lock.unlock()

        if changed {
            saveToDisk(snapshot)
        }
    }

    private func loadFromDisk() {
        guard fm.fileExists(atPath: storageURL.path),
              let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let payload = try? decoder.decode(StoragePayload.self, from: data) {
            lock.lock()
            rules = payload.rules
            lock.unlock()
        }
    }

    private func saveToDisk(_ snapshot: [Rule]) {
        let dir = storageURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let payload = StoragePayload(version: 1, rules: snapshot)
        if let data = try? encoder.encode(payload) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
