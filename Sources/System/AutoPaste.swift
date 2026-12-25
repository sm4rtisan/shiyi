import Cocoa
import Carbon
import ApplicationServices

/// 辅助功能权限与自动粘贴
enum AutoPaster {
    static var isAccessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    @discardableResult
    /// 弹出系统的辅助功能授权提示，返回当前是否已授权
    static func promptAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 打开系统设置中的辅助功能页面
    static func openAccessibilitySettings() {
        promptAccessibilityPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 判断一个进程能否作为粘贴目标（排除自身与无效进程）
    static func shouldTrack(processIdentifier: pid_t, ownProcessIdentifier: pid_t = ProcessInfo.processInfo.processIdentifier) -> Bool {
        processIdentifier > 0 && processIdentifier != ownProcessIdentifier
    }

    /// 构造 ⌘V 的按下与松开事件
    static func pasteKeyEvents(source: CGEventSource? = CGEventSource(stateID: .combinedSessionState)) -> (keyDown: CGEvent, keyUp: CGEvent)? {
        let keyCode = CGKeyCode(kVK_ANSI_V)
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return nil
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        return (keyDown, keyUp)
    }

    /// 仅向目标进程发送 ⌘V
    private static func postPasteShortcut(to pid: pid_t) {
        guard let events = pasteKeyEvents() else { return }
        events.keyDown.postToPid(pid)
        events.keyUp.postToPid(pid)
    }

    @discardableResult
    /// 激活目标应用；目标不可用时改为隐藏自己。返回目标是否可用
    static func activate(_ targetApp: NSRunningApplication?) -> Bool {
        if let targetApp, !targetApp.isTerminated {
            if #available(macOS 14.0, *) {
                NSApp.yieldActivation(to: targetApp)
                targetApp.activate()
            } else {
                targetApp.activate(options: .activateIgnoringOtherApps)
            }
            return true
        }
        NSApp.hide(nil)
        return false
    }

    private static var pending: PasteRequest?

    static func cancelPending() {
        pending?.cancel()
        pending = nil
    }

    static func activated(pid: pid_t) {
        if let pending, pid != pending.target { cancelPending() }
    }

    static func begin(target: pid_t, changeCount: Int) -> PasteRequest {
        cancelPending()
        let request = PasteRequest(target: target, count: changeCount)
        pending = request
        return request
    }

    static func activateAndPaste(to target: NSRunningApplication, changeCount: Int) {
        let request = begin(target: target.processIdentifier, changeCount: changeCount)
        guard activate(target) else { cancelPending(); return }
        func check() {
            guard pending === request else { return }
            let decision = request.check(front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                         terminated: target.isTerminated, trusted: isAccessibilityGranted,
                                         count: NSPasteboard.general.changeCount)
            switch decision {
            case .wait(let delay):
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { check() }
            case .send:
                pending = nil
                postPasteShortcut(to: target.processIdentifier)
            case .cancel:
                pending = nil
            }
        }
        check()
    }
}

final class PasteRequest {
    enum Decision: Equatable { case wait(TimeInterval), send, cancel }
    let target: pid_t
    let count: Int
    private let deadline: TimeInterval
    private var activated = false
    private var finished = false

    init(target: pid_t, count: Int, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.target = target
        self.count = count
        deadline = now + 0.5
    }

    func cancel() { finished = true }

    func check(front: pid_t?, terminated: Bool, trusted: Bool, count: Int,
               now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Decision {
        guard !finished, !terminated, trusted, self.count == count, now < deadline else {
            finished = true
            return .cancel
        }
        if front == target {
            if activated { finished = true; return .send }
            activated = true
            return .wait(0.05)
        }
        if !activated && (front == nil || front == ProcessInfo.processInfo.processIdentifier) {
            return .wait(0.02)
        }
        finished = true
        return .cancel
    }
}
