import Cocoa

let board = NSPasteboard.withUniqueName()
defer { board.releaseGlobally() }
func now() -> Double { ProcessInfo.processInfo.systemUptime }
for interval in [0.7,0.35,0.2] {
    for _ in 1...3 {
        var count = board.changeCount
        var latencies = [Double]()
        let start = now()
        var next = start + interval
        var index = 0
        while now()-start < 4.95 {
            let write = index == 20 ? next : start + Double(index)*0.24
            Thread.sleep(until: Date(timeIntervalSinceNow:max(0,min(write,next)-now())))
            if now() >= write && index < 20 {
                board.clearContents()
                board.setString(String(index),forType:.string)
                index += 1
            }
            if now() >= next {
                let current = board.changeCount
                if current != count, let s = board.string(forType:.string), let i = Int(s) {
                    count = current
                    latencies.append(now()-start-Double(i)*0.24)
                }
                next += interval
            }
            if index == 20 && next > start+4.95 { break }
        }
        let cpu = clock()
        for _ in 0..<1000 { _ = board.changeCount }
        print(interval,latencies.count,Int(latencies.reduce(0,+)*1000/Double(latencies.count)),clock()-cpu)
    }
}
