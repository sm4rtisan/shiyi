import Cocoa

// 使用各版本真实的读写实现；每一步都在独立进程中执行。
let suite = CommandLine.arguments[1]
let path = URL(fileURLWithPath: CommandLine.arguments[2])
let step = CommandLine.arguments[3]
let defaults = UserDefaults(suiteName: suite)!
func sample(_ text: String) -> ClipItem {
    ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
             date: Date(), source: "Sample", isPinned: true)
}
#if LEGACY
let history = ClipboardStore(defaults: defaults)
if step == "legacy" {
    history.retentionDays = 15
    history.record(sample("旧版独立样本"))
    history.flushHistory()
    defaults.synchronize()
} else {
    assert(history.items.map(\.text) == ["旧版独立样本"])
    assert(history.items.first?.isPinned == true)
}
#else
let history = ClipboardStore(defaults: defaults, location: .isolated(path))
assert(history.storageError == nil && history.retentionDays == 15)
switch step {
case "upgrade":
    assert(history.items.isEmpty)
    history.record(sample("新版独立样本"))
case "restart", "return":
    assert(history.items.map(\.text) == ["新版独立样本"])
    assert(history.items.first?.isPinned == true)
case "clear":
    assert(history.clear())
case "empty":
    assert(history.items.isEmpty && defaults.data(forKey: "clipboardItems") != nil)
    defaults.removePersistentDomain(forName: suite)
default:
    fatalError("unexpected step")
}
#endif
print("PASS", step)
