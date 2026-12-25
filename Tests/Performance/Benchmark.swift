import Cocoa

extension Launcher {
    func benchmark() {
        let suite = "shiyi.measure.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: suite)!
        func clock() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
        func memory() -> Int {
            var info = mach_task_basic_info()
            var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: info)/4)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                    task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &n)
                }
            }
            return Int(info.resident_size / 1048576)
        }
        var rows = [ClipItem]()
        func add(_ kind: NSPasteboard.PasteboardType, _ data: Data) {
            rows.append(ClipItem(payloads: [[kind.rawValue:data]], date: Date(), source: "Sample"))
        }
        autoreleasepool {
            for i in 0..<2000 { add(.string, Data("会议安排记录 sample \(i)".utf8)) }
            add(.string, Data((String(repeating:"长",count:51000)+"目标").utf8))
            for i in 0..<30 {
                let w = i == 29 ? 2200 : 720
                let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:w,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:w*4,bitsPerPixel:32)!
                memset(bitmap.bitmapData!, Int32(140+i), w*w*4)
                add(.tiff, bitmap.representation(using:.tiff,properties:[.compressionMethod:NSBitmapImageRep.TIFFCompression.none.rawValue])!)
            }
            let seed = try! HistoryDatabase(historyLocation, exclusive: false)
            for row in rows { try! seed.commit(put: row) }
            print("sample", rows.last!.size)
            rows.removeAll()
        }
        var peak = 0
        func measure(_ label: String, _ work: () -> Void) {
            let start = clock()
            autoreleasepool { work() }
            print(label, Double(Int((clock()-start)*10))/10, memory())
        }
        func draw() { panel.displayIfNeeded(); CATransaction.flush() }
        for pass in 1...2 {
            // 两轮间让系统处理窗口关闭和未完成的绘制，避免只在异步加载时才清空事件队列。
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
            print("pass", pass)
            measure("open") {
                if pass == 1 {
                    clipboard = ClipboardStore(defaults:prefs, location:historyLocation, exclusive:false) { _,_ in "" }
                    clipboard.prewarmPinyin()
                    clipboard.prewarmImageOCR()
                }
                filter(); show(); draw()
            }
            let sample = ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data("one row".utf8)]], date: Date(), source: "Sample")
            let before = historyLocation.files(historyLocation.images).map { try! $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate! }.sorted()
            measure("write") { clipboard.record(sample) }
            clipboard.remove(fingerprint:sample.fingerprint)
            precondition(clipboard.items.count == 2031 && clipboard.storageError == nil)
            let after = historyLocation.files(historyLocation.images).map { try! $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate! }.sorted()
            precondition(before == after && before.count == 30)
            print("disk", clipboard.usage.total)
            let terms = ["h","hy","hyj","hyjl"]
            measure("search") { for q in terms { _ = clipboard.search(q) } }
            measure("input") { for q in terms { input.stringValue=q; filter(); draw() } }
            input.stringValue=""
            measure("category") { for k: ClipKind? in [.text,.image,nil] { selectFilterKind(k); draw() } }
            selectFilterKind(.image)
            peak = 0
            measure("images") {
                for i in (0..<30).reversed() {
                    autoreleasepool {
                        table.selectRowIndexes(IndexSet(integer:i),byExtendingSelection:false)
                        let end = clock()+2000
                        while previewImage.image == nil && clock()<end {
                            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.001))
                        }
                        draw(); peak = max(peak,memory())
                    }
                }
            }
            print("peak",peak)
            measure("zoom") { previewImage.onClick?(); NSApp.windows.forEach{$0.displayIfNeeded()}; CATransaction.flush() }
            measure("close") { panel.dismissImage(); draw() }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
            print("settled", memory())
            selectFilterKind(nil); panel.orderOut(nil)
        }
        clipboard.clear()
        prefs.removePersistentDomain(forName:suite)
        NSApp.terminate(nil)
    }
}
