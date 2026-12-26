import AppKit
import Foundation

/// 轻量级更新检查器：读取公开的 app-updates 清单（versions.json），源码仓库可保持私有。
/// 与 LaunchOS/BENTV 等家族成员同一机制：推送 versions.json 即发版。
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
    private var isChecking = false

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    var currentBuild: Int {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return Int(raw) ?? 0
    }

    /// 清单版本比本地新才算有更新
    var hasUpdate: Bool {
        guard let l = latest else { return false }
        if l.version != currentVersion { return true }
        return (l.build ?? 0) > currentBuild
    }

    /// 启动时静默检查（每 24 小时最多一次，仅发现新版本时提示）
    func checkInBackgroundIfNeeded(onNewVersion: ((AppRelease) -> Void)? = nil) {
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        if Date().timeIntervalSince1970 - last < autoCheckInterval { return }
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

        URLSession.shared.dataTask(with: req) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isChecking = false
                self.lastCheckDate = Date()
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: self.lastCheckKey)

                if let error {
                    self.lastCheckError = error.localizedDescription
                    self.latest = nil
                    completion?(error.localizedDescription)
                    return
                }
                self.lastCheckError = nil
                guard let data,
                      let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else {
                    self.latest = nil
                    completion?("清单解析失败")
                    return
                }
                self.latest = manifest.apps[self.appKey]

                if let release = self.latest, self.isNewer(release), let onNewVersion {
                    onNewVersion(release)
                }
                completion?(nil)
            }
        }.resume()
    }

    private func isNewer(_ release: AppRelease) -> Bool {
        if release.version != currentVersion { return true }
        return (release.build ?? 0) > currentBuild
    }
}
