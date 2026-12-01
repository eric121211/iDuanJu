import CryptoKit
import SwiftUI
import UIKit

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
            if let disk = self.diskImage(for: url) {
                self.memory.setObject(disk, forKey: url as NSURL)
                return disk
            }
            guard let image = await self.download(url) else { return nil }
            self.memory.setObject(image, forKey: url as NSURL)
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

    private func diskImage(for url: URL) -> UIImage? {
        let file = fileURL(for: url)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let modified = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < maxAge,
              let data = try? Data(contentsOf: file),
              let image = UIImage(data: data) else { return nil }
        return image
    }

    private func download(_ url: URL) async -> UIImage? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("iDuanJu/FootballLive", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let image = UIImage(data: data) else { return nil }
        try? data.write(to: fileURL(for: url), options: .atomic)
        return image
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
            guard let url else {
                image = nil
                return
            }
            if let cached = FootballLogoStore.shared.cachedImage(for: url) {
                image = cached
                return
            }
            image = await FootballLogoStore.shared.image(for: url)
        }
    }
}
