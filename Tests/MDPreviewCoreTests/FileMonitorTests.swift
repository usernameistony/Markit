import Testing
import Foundation
@testable import MDPreviewCore

private final class ResumeGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    /// 返回 true 表示本次调用「抢到」了首次 resume
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

@Suite("FileMonitor 外部变更监听")
@MainActor
struct FileMonitorTests {

    private func tempFile(_ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mdp-monitor-\(UUID().uuidString).md")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test("外部写入触发 .modified")
    func detectsWrite() async throws {
        let url = try tempFile("initial")
        defer { try? FileManager.default.removeItem(at: url) }

        var monitor: FileMonitor?
        let guardBox = ResumeGuard()

        let event: FileMonitor.Event? = await withCheckedContinuation { cont in
            monitor = FileMonitor(url: url) { ev in
                if guardBox.claim() { cont.resume(returning: ev) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                try? "changed on disk".write(to: url, atomically: false, encoding: .utf8)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3.0) {
                if guardBox.claim() { cont.resume(returning: nil) }
            }
        }
        monitor?.stop()
        #expect(event == .modified)
    }

    @Test("文件删除触发 .deleted")
    func detectsDelete() async throws {
        let url = try tempFile("initial")

        var monitor: FileMonitor?
        let guardBox = ResumeGuard()

        let event: FileMonitor.Event? = await withCheckedContinuation { cont in
            monitor = FileMonitor(url: url) { ev in
                if guardBox.claim() { cont.resume(returning: ev) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
                try? FileManager.default.removeItem(at: url)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3.0) {
                if guardBox.claim() { cont.resume(returning: nil) }
            }
        }
        monitor?.stop()
        #expect(event == .deleted)
    }

    @Test("文件删除后又出现：先报 .deleted，再报 .modified，之后的写入继续能收到",
          arguments: [false, true])
    func detectsRecreate(forcePolling: Bool) async throws {
        let url = try tempFile("initial")
        defer { try? FileManager.default.removeItem(at: url) }

        final class Box: @unchecked Sendable {
            var events: [FileMonitor.Event] = []
            var waiter: CheckedContinuation<Void, Never>?
            var target = 0
            /// 第几次等待。超时只放行自己那一次：上一步的超时晚到时不能把下一步提前放行
            /// （主线程被别的测试占住时，三步加起来会超过 3 秒）
            var step = 0
        }
        let box = Box()
        let monitor = FileMonitor(url: url, forcePolling: forcePolling) { ev in
            box.events.append(ev)
            if box.events.count == box.target, let w = box.waiter {
                box.waiter = nil
                w.resume()
            }
        }
        defer { monitor.stop() }

        func wait(for count: Int, _ action: @escaping @Sendable () -> Void) async {
            await withCheckedContinuation { cont in
                box.step += 1
                let step = box.step
                box.target = count
                box.waiter = cont
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3, execute: action)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                    if box.step == step, let w = box.waiter { box.waiter = nil; w.resume() }
                }
            }
        }

        await wait(for: 1) { try? FileManager.default.removeItem(at: url) }
        await wait(for: 2) { try? "back again".write(to: url, atomically: true, encoding: .utf8) }
        await wait(for: 3) { try? "and edited".write(to: url, atomically: false, encoding: .utf8) }
        #expect(box.events == [.deleted, .modified, .modified])
    }

    @Test("readText 读回内容（含中文）")
    func readsText() throws {
        let url = try tempFile("hello 世界\n第二行")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(FileMonitor.readText(at: url) == "hello 世界\n第二行")
    }
}
