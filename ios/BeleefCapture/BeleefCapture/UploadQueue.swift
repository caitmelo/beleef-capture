import Foundation
import Network

/// Uploads saved scans only when a real host is configured. Failures stay queued.
final class UploadQueue {
    static let shared = UploadQueue()

    private var monitor: NWPathMonitor?
    private var draining = false
    private let queueURL: URL

    private init() {
        queueURL = ScanArchive.documents().appendingPathComponent("upload-queue.json")
    }

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { await self?.drain() }
        }
        monitor.start(queue: DispatchQueue(label: "beleef.upload"))
        self.monitor = monitor
    }

    static func usableEndpoint(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("trycloudflare.com"),
              let url = URL(string: trimmed), let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private struct Item: Codable { var id: String; var endpoint: String }

    private func load() -> [Item] {
        guard let data = try? Data(contentsOf: queueURL),
              let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return items
    }

    private func save(_ items: [Item]) {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: queueURL, options: .atomic)
    }

    func enqueue(id: String, endpoint: String) {
        var items = load().filter { $0.id != id }
        items.append(Item(id: id, endpoint: endpoint))
        save(items)
        guard Self.usableEndpoint(endpoint) != nil else {
            ScanArchive.updateState(id: id, state: "saved")
            return
        }
        ScanArchive.updateState(id: id, state: "queued")
        Task { await drain() }
    }

    private func drain() async {
        if draining { return }
        draining = true
        defer { draining = false }
        var pending = load()
        var delay: UInt64 = 2
        var index = 0
        while index < pending.count {
            if Task.isCancelled { return }
            let item = pending[index]
            guard let endpoint = Self.usableEndpoint(item.endpoint) else {
                ScanArchive.updateState(id: item.id, state: "saved")
                pending.remove(at: index)
                save(pending)
                continue
            }
            let jsonURL = ScanArchive.jsonURL(item.id)
            let usdzURL = ScanArchive.usdzURL(item.id)
            guard let json = try? Data(contentsOf: jsonURL), let usdz = try? Data(contentsOf: usdzURL) else {
                pending.remove(at: index)
                save(pending)
                continue
            }
            let scan = ScanArchive.list().first { $0.id == item.id }
            do {
                _ = try await UploadClient.upload(
                    endpoint: endpoint,
                    json: json,
                    usdz: usdz,
                    addressLine1: scan?.addressLine1 ?? "",
                    addressLine2: scan?.addressLine2 ?? "",
                    onProgress: { _ in }
                )
                ScanArchive.updateState(id: item.id, state: "uploaded")
                pending.remove(at: index)
                save(pending)
                delay = 2
            } catch {
                ScanArchive.updateState(id: item.id, state: "queued")
                try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
                delay = min(delay * 2, 60)
                index += 1
            }
        }
    }
}
