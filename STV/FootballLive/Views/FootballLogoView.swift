import CryptoKit
import SwiftUI
import UIKit

/// `UIImage` 在 Swift 5 并发检查下没有 Sendable 标注，但解码结果只读且跨线程传递安全。
private struct DecodedLogo: @unchecked Sendable {
    let image: UIImage?
}

/// 球队队徽 / 联赛标识缓存：内存 NSCache + 磁盘缓存 + 请求合并，
/// 同一图标在列表、详情、切换日期时只下载一次，之后直接读本地。
@MainActor
final class FootballLogoStore {
    static let shared = FootballLogoStore()

    private let memory = NSCache<NSURL, UIImage>()
    /// 同一个 URL 的并发请求合并成一个任务。
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    private let directory: URL
    /// 队徽基本不变；30 天后重新拉取一次即可。
    private let maxAge: TimeInterval = 30 * 24 * 60 * 60

    private init() {
        memory.countLimit = 240
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        directory = base.appendingPathComponent("FootballLogos", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 内存里已有的图标（用于首帧直接绘制，避免占位图闪一下）。
    func cachedImage(for url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let cached = memory.object(forKey: url as NSURL) { return cached }
        if let running = inflight[url] { return await running.value }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            let file = self.fileURL(for: url)
            if let data = await Self.readData(at: file, maxAge: self.maxAge),
               let disk = await Self.decode(data) {
                self.memory.setObject(disk, forKey: url as NSURL)
                return disk
            }
            guard let data = await self.downloadData(url),
                  let image = await Self.decode(data) else { return nil }
            self.memory.setObject(image, forKey: url as NSURL)
            await Self.writeData(data, to: file)
            await Self.trimCache(directory: self.directory, maxCount: 320)
            return image
        }
        inflight[url] = task
        let image = await task.value
        inflight[url] = nil
        return image
    }

    /// 设置里的“清空缓存”会调用这里，一并清掉队徽磁盘缓存。
    func removeAll() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 磁盘读放在后台，避免主线程按帧读文件。
    nonisolated private static func readData(at url: URL, maxAge: TimeInterval) async -> Data? {
        await Task.detached(priority: .utility) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let modified = attributes[.modificationDate] as? Date,
                  Date().timeIntervalSince(modified) < maxAge else { return nil }
            return try? Data(contentsOf: url)
        }.value
    }

    /// 磁盘写与容量淘汰同样放在后台。
    nonisolated private static func writeData(_ data: Data, to url: URL) async {
        await Task.detached(priority: .utility) {
            try? data.write(to: url, options: .atomic)
        }.value
    }

    /// 控制磁盘缓存数量，超出时按修改时间淘汰最旧的文件。
    nonisolated private static func trimCache(directory: URL, maxCount: Int) async {
        await Task.detached(priority: .utility) {
            let manager = FileManager.default
            guard let files = try? manager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ), files.count > maxCount else { return }
            let sorted = files.sorted {
                let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return left < right
            }
            for file in sorted.prefix(files.count - maxCount) {
                try? manager.removeItem(at: file)
            }
        }.value
    }

    /// 图片解码放在后台，避免列表首帧在主线程集中解码队徽。
    nonisolated private static func decode(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .utility) {
            DecodedLogo(image: UIImage(data: data))
        }.value.image
    }

    private func downloadData(_ url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("iDuanJu/FootballLive", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return nil }
        return data
    }

    private func fileURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return directory.appendingPathComponent(digest + ".img")
    }
}

/// 队徽 / 联赛标识视图：带缓存与占位图，替代 AsyncImage 的重复网络加载。
struct FootballLogoView: View {
    let url: URL?
    let size: CGFloat
    var placeholder: String = "shield.fill"
    var placeholderColor: Color? = nil
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: placeholder)
                    .font(.system(size: max(11, size * 0.6)))
                    .foregroundStyle(placeholderColor ?? STVTheme.tertiary)
            }
        }
        .frame(width: size, height: size)
        .task(id: url) {
            // URL 变化时先清掉旧队标，避免短暂显示上一支球队/联赛的图标。
            image = nil
            guard let url else { return }
            if let cached = FootballLogoStore.shared.cachedImage(for: url) {
                image = cached
                return
            }
            image = await FootballLogoStore.shared.image(for: url)
        }
    }
}
