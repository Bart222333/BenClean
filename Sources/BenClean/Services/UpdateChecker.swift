import AppKit
import Foundation

/// 轻量级更新检查器：读取公开的 app-updates 清单（versions.json），源码仓库可保持私有。
/// 采用语义化数值版本比较（杜绝本地新版被误判为需降级），且仅在请求成功解析后写入 24h 节流时间戳。
final class UpdateChecker {
    static let shared = UpdateChecker()

    private let appKey = "BenClean"
    private let manifestURL = URL(string: "https://raw.githubusercontent.com/Bart222333/app-updates/main/versions.json")!
    private let lastCheckKey = "BenClean.UpdateChecker.lastCheckTimestamp"
    private let autoCheckInterval: TimeInterval = 24 * 60 * 60

    struct AppRelease: Decodable {
        let version: String
        let build: Int?
        let release_date: String?
        let notes: String?
        let download_url: String?
    }

    private struct Manifest: Decodable {
        let apps: [String: AppRelease]
    }

    private(set) var latest: AppRelease?
    private(set) var lastCheckDate: Date?
    private(set) var lastCheckError: String?
    private(set) var isChecking = false

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    var currentBuild: Int {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return Int(raw) ?? 0
    }

    /// 清单版本严格高于本地版本才算有更新
    var hasUpdate: Bool {
        guard let l = latest else { return false }
        return Self.isReleaseNewer(
            remoteVersion: l.version,
            remoteBuild: l.build ?? 0,
            localVersion: currentVersion,
            localBuild: currentBuild
        )
    }

    /// 启动时静默检查（每 24 小时最多一次，断网失败不计入节流冷却）
    func checkInBackgroundIfNeeded(onNewVersion: ((AppRelease) -> Void)? = nil) {
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        if last > 0, Date().timeIntervalSince1970 - last < autoCheckInterval { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.check(interactive: false, onNewVersion: onNewVersion)
        }
    }

    /// 手动或静默检查更新；completion 在主线程回调（error 文案 / nil 成功）
    func check(interactive: Bool,
               onNewVersion: ((AppRelease) -> Void)? = nil,
               completion: ((String?) -> Void)? = nil) {
        guard !isChecking else { return }
        isChecking = true

        var req = URLRequest(url: manifestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("BenClean/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isChecking = false
                let now = Date()
                self.lastCheckDate = now

                if let error {
                    self.lastCheckError = error.localizedDescription
                    completion?(error.localizedDescription)
                    return
                }
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    let msg = "服务器返回 HTTP \(http.statusCode)"
                    self.lastCheckError = msg
                    completion?(msg)
                    return
                }
                guard let data,
                      let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
                    self.lastCheckError = "更新清单解析失败"
                    completion?("更新清单解析失败")
                    return
                }

                // 仅在网络与解析均成功后才记录 24h 节流时间戳，防止开机未联网锁死一整天
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: self.lastCheckKey)
                self.lastCheckError = nil
                self.latest = manifest.apps[self.appKey]

                if let release = self.latest, self.hasUpdate, let onNewVersion {
                    onNewVersion(release)
                }
                completion?(nil)
            }
        }.resume()
    }

    /// 语义化数值版本比较（支持带 v 前缀与不等长段数如 1.2 vs 1.2.0）
    static func isReleaseNewer(remoteVersion: String,
                               remoteBuild: Int,
                               localVersion: String,
                               localBuild: Int) -> Bool {
        func normalize(_ v: String) -> [Int] {
            var s = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
            // 截掉可能的预发布后缀（如 -beta）取主数字段
            let core = s.split(separator: "-", maxSplits: 1).first.map(String.init) ?? s
            var parts = core.split(separator: ".").map { Int($0) ?? 0 }
            while parts.count > 1 && parts.last == 0 {
                parts.removeLast()
            }
            return parts.isEmpty ? [0] : parts
        }

        let rParts = normalize(remoteVersion)
        let lParts = normalize(localVersion)
        let maxCount = max(rParts.count, lParts.count)
        for i in 0..<maxCount {
            let rv = i < rParts.count ? rParts[i] : 0
            let lv = i < lParts.count ? lParts[i] : 0
            if rv != lv { return rv > lv }
        }
        return remoteBuild > localBuild
    }
}
