// MaintenanceLive.swift: MAINTENANCE on the real Mac (v9, 15.12.2026). Reads the picture (MInputs) the pure checks in
// Maintenance.swift judge, then does the fixes. Never acts in a dry run or in test mode (CLEANSTART_TEST_PREFIX): then it
// writes would-run-maintain.sh instead. Log: maintenance-log.txt; the last report: last-maintenance.json (state folder).
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

struct MReport: Codable {
    var taken: String
    var dry: Bool
    var findings: [MFinding]
    var notes: [String]
    var text: String { Maint.report(findings, notes: notes, dry: dry, taken: taken) }
}

final class Maintainer {
    let store: Store
    let isTest: Bool
    var policy: MPolicy
    /// The app that was in front before Clean Start (pressing MAINTENANCE brings Clean Start forward; the check is about
    /// the app Marko was trying to use). Set by the window's activation observer.
    var lastOtherFront: Int32? = nil
    var settingsURL: URL { store.dir.appendingPathComponent("maintenance-settings.json") }
    var logURL: URL { store.dir.appendingPathComponent("maintenance-log.txt") }

    init(store: Store, isTest: Bool) {
        self.store = store
        self.isTest = isTest
        policy = MPolicy()
        if let d = try? Data(contentsOf: store.dir.appendingPathComponent("maintenance-settings.json")),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            policy.fixWithoutAsking = j["fixWithoutAsking"] as? Bool ?? false
            if let v = j["tapMs"] as? Double { policy.tapMs = v }
            if let v = j["cpuPct"] as? Double { policy.cpuPct = v }
        }
    }

    func setFixWithoutAsking(_ on: Bool) {
        policy.fixWithoutAsking = on
        store.ensureDir()
        let d: [String: Any] = ["fixWithoutAsking": on, "tapMs": policy.tapMs, "cpuPct": policy.cpuPct]
        if let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: settingsURL) }
        log("setting: fix without asking \(on ? "ON" : "OFF")")
    }

    func log(_ s: String) {
        store.ensureDir()
        let line = "\(stamp()) \(s)\n"
        if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: logURL) }
    }

    // MARK: reading the Mac

    /// v10: apps with kit tap-guard switch their own taps off while they have no use for them; each writes its pid here.
    static func guarded() -> [Int32] {
        let dir = NSHomeDirectory() + "/.mantra/taps"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }.compactMap {
            guard let d = FileManager.default.contents(atPath: dir + "/" + $0),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
            return (o["pid"] as? NSNumber)?.int32Value
        }
    }
    static func taps() -> [MTap] {
        var n: UInt32 = 0
        var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: 256)
        guard CGGetEventTapList(256, &list, &n) == .success else { return [] }
        return list.prefix(Int(n)).map { t in
            MTap(id: t.eventTapID, pid: t.tappingProcess, filter: t.options.rawValue == 0, enabled: t.enabled,
                 avgMs: Double(t.avgUsecLatency) / 1000, maxMs: Double(t.maxUsecLatency) / 1000, mask: t.eventsOfInterest)
        }
    }

    static func secureInputPID() -> Int32? {
        let r = runTimed("/usr/sbin/ioreg", ["-l", "-w", "0", "-d", "1", "-k", "IOConsoleUsers"], 10)
        let text = r.out.isEmpty ? runTimed("/usr/sbin/ioreg", ["-l", "-w", "0"], 15).out : r.out
        guard let range = text.range(of: "\"kCGSSessionSecureInputPID\"=") else { return nil }
        let digits = text[range.upperBound...].prefix { $0.isNumber }
        return Int32(digits)
    }

    static func windows() -> [MWindow] {
        guard let a = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return a.compactMap { d in
            guard let b = d[kCGWindowBounds as String] as? [String: Any] else { return nil }
            func n(_ k: String) -> Double { (b[k] as? NSNumber)?.doubleValue ?? 0 }
            return MWindow(pid: (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0,
                           owner: d[kCGWindowOwnerName as String] as? String ?? "", name: d[kCGWindowName as String] as? String ?? "",
                           layer: (d[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
                           alpha: (d[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                           x: n("X"), y: n("Y"), w: n("Width"), h: n("Height"))
        }
    }

    /// pid -> (%cpu, rss MB, executable path) from ps.
    static func ps() -> [Int32: (cpu: Double, rss: Double, exe: String)] {
        var out: [Int32: (cpu: Double, rss: Double, exe: String)] = [:]
        for line in runTimed("/bin/ps", ["-Ao", "pid=,pcpu=,rss=,comm="], 10).out.split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard f.count == 4, let pid = Int32(f[0]), let c = Double(f[1]), let r = Double(f[2]) else { continue }
            out[pid] = (cpu: c, rss: r / 1024, exe: String(f[3]))
        }
        return out
    }

    /// The exact arguments a process was started with (sysctl KERN_PROCARGS2), without argv[0].
    static func argv(_ pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
        var argc: Int32 = 0
        memcpy(&argc, buf, 4)
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }     // the exec path
        while i < size && buf[i] == 0 { i += 1 }
        var args: [String] = []
        while args.count < Int(argc) && i < size {
            let s = i
            while i < size && buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[s..<i], as: UTF8.self))
            i += 1
        }
        return Array(args.dropFirst())
    }

    static func procs(_ table: [Int32: (cpu: Double, rss: Double, exe: String)]) -> [MProc] {
        var apps: [Int32: NSRunningApplication] = [:]
        for a in NSWorkspace.shared.runningApplications { apps[a.processIdentifier] = a }
        return table.map { pid, v in
            if let a = apps[pid] {
                return MProc(pid: pid, name: a.localizedName ?? (v.exe as NSString).lastPathComponent, bundleID: a.bundleIdentifier ?? "",
                             bundlePath: a.bundleURL?.path ?? "", exe: a.executableURL?.path ?? v.exe, args: [],
                             isApp: a.activationPolicy != .prohibited, rssMB: v.rss)
            }
            return MProc(pid: pid, name: (v.exe as NSString).lastPathComponent, exe: v.exe, rssMB: v.rss)
        }
    }

    /// Apps that do not answer an Accessibility question within 2 s, asked twice (needs Accessibility for Clean Start).
    static func unresponsive() -> (checked: Bool, pids: [Int32]) {
        guard AXIsProcessTrusted() else { return (false, []) }
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular || $0.bundleIdentifier == "com.apple.dock" || $0.bundleIdentifier == "com.apple.finder"
        }.map { $0.processIdentifier }.filter { $0 != getpid() }
        func ask(_ pids: [Int32], _ timeout: Float) -> [Int32] {
            var bad: [Int32] = []
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: pids.count) { k in
                let el = AXUIElementCreateApplication(pids[k])
                AXUIElementSetMessagingTimeout(el, timeout)
                var v: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &v) == .cannotComplete {
                    lock.lock(); bad.append(pids[k]); lock.unlock()
                }
            }
            return bad
        }
        let first = ask(apps, 2)
        return (true, first.isEmpty ? [] : ask(first, 3))
    }

    static func guardStatus() -> String? {
        let g = NSHomeDirectory() + "/.local/bin/guard"
        guard FileManager.default.isExecutableFile(atPath: g) else { return nil }
        let r = runTimed(g, ["status"], 6)
        return r.status == 0 ? r.out.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    static func memoryLevel() -> Int {
        var v: Int32 = 1
        var s = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &v, &s, nil, 0) == 0 ? Int(v) : 1
    }

    /// The whole picture: about 5 s (taps read four times, CPU and the guard at start and end, hang check alongside).
    func probe() -> MInputs {
        var i = MInputs()
        i.selfPID = getpid()
        i.taken = stamp()
        var hang: (checked: Bool, pids: [Int32]) = (false, [])
        let hangDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { hang = Maintainer.unresponsive(); hangDone.signal() }
        i.guardFirst = Maintainer.guardStatus()
        let ps1 = Maintainer.ps()
        for k in 0..<4 {
            i.taps.append(Maintainer.taps())
            if k < 3 { Thread.sleep(forTimeInterval: 1.5) }
        }
        i.guarded = Maintainer.guarded()
        let ps2 = Maintainer.ps()
        i.cpu = [ps1, ps2].map { t in Dictionary(uniqueKeysWithValues: t.map { (String($0.key), $0.value.cpu) }) }
        i.guardLast = Maintainer.guardStatus()
        i.secureInputPID = Maintainer.secureInputPID()
        i.windows = Maintainer.windows()
        i.screens = NSScreen.screens.map { [Double($0.frame.width), Double($0.frame.height)] }
        i.procs = Maintainer.procs(ps2)
        i.memoryLevel = Maintainer.memoryLevel()
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) {
            i.diskFreeGB = Double(v.volumeAvailableCapacityForImportantUsage ?? 0) / 1e9
            i.diskTotalGB = Double(v.volumeTotalCapacity ?? 0) / 1e9
        }
        i.frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if i.frontPID == getpid(), let o = lastOtherFront, Maintainer.alive(o) { i.frontPID = o }
        if let fp = i.frontPID, let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] {
            let shown = Set(i.windows.filter { $0.pid == fp }.map { "\($0.x),\($0.y),\($0.w),\($0.h),\($0.name)" })
            i.frontElsewhere = all.compactMap { d -> MWindow? in
                guard (d[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == fp, (d[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                      (d[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue != true,
                      let b = d[kCGWindowBounds as String] as? [String: Any] else { return nil }
                func n(_ k: String) -> Double { (b[k] as? NSNumber)?.doubleValue ?? 0 }
                let w = MWindow(pid: fp, owner: d[kCGWindowOwnerName as String] as? String ?? "", name: d[kCGWindowName as String] as? String ?? "",
                                layer: 0, alpha: (d[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1, x: n("X"), y: n("Y"), w: n("Width"), h: n("Height"))
                guard w.w >= 300, w.h >= 200, w.alpha > 0.05, !shown.contains("\(w.x),\(w.y),\(w.w),\(w.h),\(w.name)") else { return nil }
                return w
            }
        }
        var la = [Double](repeating: 0, count: 3)
        if getloadavg(&la, 3) == 3 { i.loadAvg = la }
        i.cpuCount = ProcessInfo.processInfo.activeProcessorCount
        _ = hangDone.wait(timeout: .now() + 15)
        i.hangChecked = hang.checked
        i.unresponsive = hang.pids
        return i
    }

    // MARK: the run

    /// Checks, then fixes what is safe (auto), plus the ask findings named in `yes`. Dry run and test mode change nothing.
    func run(dry: Bool, inputs: MInputs? = nil, yes: Set<String> = []) -> MReport {
        var i = inputs ?? probe()
        if i.taken.isEmpty { i.taken = stamp() }
        // the arguments are read only for the processes a finding names (sysctl per pid)
        let (found, notes) = Maint.diagnose(i, policy)
        var f = found.map { x -> MFinding in
            var x = x
            if x.pid > 0 && inputs == nil { x.args = Maintainer.argv(x.pid) }
            return x
        }
        // the args go into the fix words too
        f = f.map { x in
            var x = x
            if !x.args.isEmpty && (x.action == .relaunch || x.action == .forceRelaunch) && x.fix.hasPrefix("quit it and open it again.") {
                x.fix = "quit it and open it again with the same arguments (\(x.args.joined(separator: " ")))."
            }
            return x
        }
        let acting = !(dry || isTest)
        log("MAINTENANCE \(acting ? "run" : (isTest ? "test-mode run" : "dry run")): \(f.count) found: " + f.map { "\($0.id) \($0.app) [\($0.safety.rawValue)]" }.joined(separator: "; "))
        var done = Set<Int32>()
        var would: [String] = ["#!/bin/sh", "# \(APP_NAME) v\(VERSION) MAINTENANCE \(stamp()): what a real run would do. NOT RUN."]
        for k in f.indices {
            let x = f[k]
            let go = x.safety == .auto || (x.safety == .ask && yes.contains(x.id))
            guard x.action != .none, x.safety != .report else { continue }
            guard go else { f[k].state = "left"; f[k].result = "waiting for your click"; continue }
            if !acting {
                f[k].state = "would"
                f[k].result = "not done (\(dry ? "dry run" : "test mode"))"
                would.append("# \(x.id): \(x.fix)")
                would.append(commandWords(x))
                continue
            }
            if x.pid > 0 && done.contains(x.pid) { f[k].state = "fixed"; f[k].result = "done with the finding above"; continue }
            let r = fix(x)
            f[k].state = r.ok ? "fixed" : "failed"
            f[k].result = r.words
            if x.pid > 0 { done.insert(x.pid) }
            log("fix \(x.id) \(x.app) \(x.action.rawValue) -> \(r.ok ? "ok" : "FAILED"): \(r.words)")
        }
        if !acting { try? would.joined(separator: "\n").appending("\n").write(to: store.dir.appendingPathComponent("would-run-maintain.sh"), atomically: true, encoding: .utf8) }
        let rep = MReport(taken: i.taken, dry: !acting, findings: f, notes: notes)
        store.ensureDir()
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(rep) { try? d.write(to: store.dir.appendingPathComponent("last-maintenance.json")) }
        log("MAINTENANCE end: found \(f.count), fixed \(f.filter { $0.state == "fixed" }.count), left \(f.filter { $0.state != "fixed" }.count)")
        return rep
    }

    /// One finding fixed on its own (Marko's click on FIX in the window).
    func fixOne(_ x: MFinding) -> MFinding {
        var x = x
        if isTest {
            x.state = "would"; x.result = "not done (test mode): \(commandWords(x))"
            log("fix \(x.id) (test mode, not done)")
            return x
        }
        let r = fix(x)
        x.state = r.ok ? "fixed" : "failed"
        x.result = r.words
        log("fix \(x.id) \(x.app) \(x.action.rawValue) (his click) -> \(r.ok ? "ok" : "FAILED"): \(r.words)")
        return x
    }

    func commandWords(_ x: MFinding) -> String {
        let reopen = x.bundlePath.isEmpty ? "" : "; open -g -a \(shq(x.bundlePath))" + (x.args.isEmpty ? "" : " --args " + x.args.map(shq).joined(separator: " "))
        switch x.action {
        case .relaunch: return "quit pid \(x.pid) (then kill -TERM \(x.pid))\(reopen)"
        case .forceRelaunch: return "quit pid \(x.pid) (then kill -KILL \(x.pid))\(reopen)"
        case .quitReopen: return "quit pid \(x.pid) (then kill -TERM \(x.pid), never KILL)\(reopen)"
        case .restartDock: return "/usr/bin/killall Dock"
        case .restartFinder: return "/usr/bin/killall Finder"
        case .releaseGuard: return "~/.local/bin/macro release-all"
        case .bringFront: return "open -a \(shq(x.bundlePath))"
        case .bringHere: return x.bundleID == "org.mozilla.firefox" ? "WebDriver BiDi browsingContext.create {type: window} on 127.0.0.1:${FIREFOXCTL_PORT:-9223}" : "macro ax-window \(shq(x.app)) unminimize || macro ax-menu \(shq(x.app)) 'File > New Window'"
        case .none: return "# nothing"
        }
    }

    // MARK: fixes

    static func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    static func waitGone(_ pid: Int32, _ seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if !alive(pid) { return true }; Thread.sleep(forTimeInterval: 0.25) }
        return !alive(pid)
    }

    /// Quit: the app's own quit first (it saves), then TERM, then KILL only when allowed.
    static func quit(_ pid: Int32, gentle: Double, term: Double, allowKill: Bool) -> (ok: Bool, how: String) {
        if !alive(pid) { return (true, "already gone") }
        if let a = NSRunningApplication(processIdentifier: pid) {
            a.terminate()   // the app's own quit: it may save first
            if waitGone(pid, gentle) { return (true, "quit") }
        }
        kill(pid, SIGTERM)
        if waitGone(pid, term) { return (true, "stopped (TERM)") }
        guard allowKill else { return (false, "did not quit within \(Int(gentle + term)) s; left running") }
        kill(pid, SIGKILL)
        return waitGone(pid, 3) ? (true, "killed (did not quit by itself)") : (false, "could not be stopped")
    }

    static func reopen(_ x: MFinding) -> (ok: Bool, how: String) {
        guard !x.bundlePath.isEmpty else { return (false, "not opened again (no app to open); start it yourself") }
        var a = ["-g", "-a", x.bundlePath]
        if !x.args.isEmpty { a += ["--args"] + x.args }
        let r = runTimed("/usr/bin/open", a, 20)
        guard r.status == 0 else { return (false, "open failed: \(r.out.trimmingCharacters(in: .whitespacesAndNewlines))") }
        let end = Date().addingTimeInterval(8)
        while Date() < end {
            let now = NSWorkspace.shared.runningApplications.filter {
                ($0.bundleURL?.path == x.bundlePath || (!x.bundleID.isEmpty && $0.bundleIdentifier == x.bundleID)) && $0.processIdentifier != x.pid
            }
            if let n = now.first { return (true, "open again (pid \(n.processIdentifier))") }
            Thread.sleep(forTimeInterval: 0.4)
        }
        return (false, "asked to open again, not seen running yet")
    }

    /// The fix that fronted Firefox on 15.12.2026: open -a (macOS raises the app and its windows; activate() from a
    /// background app is refused since macOS 14). Read back: the app in front afterwards.
    static func bringFront(_ path: String, bundleID: String, name: String) -> (ok: Bool, words: String) {
        guard !path.isEmpty else { return (false, "\(name): no app path to open") }
        let r = runTimed("/usr/bin/open", ["-a", path], 15)
        guard r.status == 0 else { return (false, "open -a \(name) failed: \(r.out)") }
        let end = Date().addingTimeInterval(4)
        while Date() < end {
            if let f = NSWorkspace.shared.frontmostApplication, f.bundleURL?.path == path || (!bundleID.isEmpty && f.bundleIdentifier == bundleID) {
                return (true, "\(name) is in front")
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return (false, "asked \(name) to come forward; the app in front is still \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
    }

    /// How many normal windows of this app are on the current desktop now.
    static func windowsHere(_ pid: Int32) -> Int {
        Maintainer.windows().filter { $0.pid == pid && $0.layer == 0 && $0.w >= 100 && $0.h >= 100 && $0.alpha > 0.05 }.count
    }

    /// The app's window is on another Space (master, 15.12.2026 08:20): open -a makes it the front app but leaves the window
    /// there. A NEW window opens on the current Space and the old one is never closed (drafts). Firefox: WebDriver BiDi
    /// browsingContext.create {type: "window"}; other apps: un-minimize, else File > New Window (or File > New) by Macro
    /// Recorder's AX menu. Read back: a window of the app on this desktop.
    static func bringHere(pid: Int32, bundleID: String, name: String, path: String) -> (ok: Bool, words: String) {
        if windowsHere(pid) > 0 { return (true, "\(name) already has a window here") }
        var tried: [String] = []
        if bundleID == "org.mozilla.firefox" {
            let env = ProcessInfo.processInfo.environment["FIREFOXCTL_PORT"].flatMap { Int($0) }
            for port in [env, 9223, 9222].compactMap({ $0 }) {
                let r = bidiNewWindow(port: port)
                tried.append("BiDi \(port): \(r)")
                if r == "ok" { break }
            }
        } else {
            let m = NSHomeDirectory() + "/.local/bin/macro"
            let u = runTimed(m, ["ax-window", name, "unminimize"], 15)
            tried.append("unminimize \(u.status)")
            if windowsHere(pid) == 0 {
                for item in ["File > New Window", "File > New"] {
                    let r = runTimed(m, ["ax-menu", name, item], 15)
                    tried.append("\(item) \(r.status)")
                    Thread.sleep(forTimeInterval: 1)
                    if windowsHere(pid) > 0 { break }
                }
            }
        }
        if !path.isEmpty { _ = runTimed("/usr/bin/open", ["-a", path], 10) }
        let end = Date().addingTimeInterval(5)
        while Date() < end { if windowsHere(pid) > 0 { return (true, "a \(name) window is on this desktop now (\(tried.joined(separator: "; "))); the old window was not closed") }; Thread.sleep(forTimeInterval: 0.3) }
        return (false, "no \(name) window came to this desktop (\(tried.joined(separator: "; "))). By hand: right-click \(name) in the Dock > Options > Assign To > This Desktop")
    }

    /// One BiDi session: session.new, browsingContext.create {type: window}, session.end. "ok" or the reason.
    static func bidiNewWindow(port: Int) -> String {
        guard let url = URL(string: "ws://127.0.0.1:\(port)/session") else { return "bad url" }
        let task = URLSession(configuration: .ephemeral).webSocketTask(with: url)
        task.resume()
        defer { task.cancel(with: .goingAway, reason: nil) }
        func call(_ id: Int, _ method: String, _ params: [String: Any]) -> [String: Any]? {
            guard let d = try? JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params]) else { return nil }
            let sent = DispatchSemaphore(value: 0)
            var ok = false
            task.send(.string(String(decoding: d, as: UTF8.self))) { e in ok = e == nil; sent.signal() }
            guard sent.wait(timeout: .now() + 5) == .success, ok else { return nil }
            let end = Date().addingTimeInterval(10)
            while Date() < end {
                let got = DispatchSemaphore(value: 0)
                var msg: [String: Any]? = nil
                task.receive { r in
                    if case .success(.string(let s)) = r { msg = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] }
                    got.signal()
                }
                guard got.wait(timeout: .now() + 10) == .success, let m = msg else { return nil }
                if (m["id"] as? Int) == id { return m }
            }
            return nil
        }
        guard let s = call(1, "session.new", ["capabilities": [String: Any]()]) else { return "no answer" }
        if s["type"] as? String == "error" { return "session refused: \(s["message"] as? String ?? s["error"] as? String ?? "?")" }
        let w = call(2, "browsingContext.create", ["type": "window"])
        _ = call(3, "session.end", [:])
        if let w, w["type"] as? String == "success" { return "ok" }
        return "window not made: \(w?["message"] as? String ?? "no answer")"
    }

    func fix(_ x: MFinding) -> (ok: Bool, words: String) {
        switch x.action {
        case .relaunch, .forceRelaunch, .quitReopen:
            let force = x.action == .forceRelaunch
            let q = Maintainer.quit(x.pid, gentle: force ? 3 : (x.action == .quitReopen ? 10 : 5), term: force ? 2 : (x.action == .quitReopen ? 10 : 4),
                                    allowKill: force || (x.action == .relaunch && x.cls == .own))
            guard q.ok else { return (false, "\(x.app): \(q.how)") }
            let o = Maintainer.reopen(x)
            return (o.ok, "\(x.app) \(q.how), \(o.how)")
        case .restartDock:
            let r = runTimed("/usr/bin/killall", ["Dock"], 10)
            return (r.status == 0, r.status == 0 ? "Dock restarted" : "killall Dock: \(r.out)")
        case .restartFinder:
            let r = runTimed("/usr/bin/killall", ["Finder"], 10)
            return (r.status == 0, r.status == 0 ? "Finder restarted" : "killall Finder: \(r.out)")
        case .releaseGuard:
            let m = NSHomeDirectory() + "/.local/bin/macro"
            let r = runTimed(m, ["release-all"], 30)
            let after = Maint.guardHeld(Maintainer.guardStatus())
            return (!after.held, after.held ? "macro release-all ran (\(r.status)) but the guard is still held" : "guard released")
        case .bringFront:
            return Maintainer.bringFront(x.bundlePath, bundleID: x.bundleID, name: x.app)
        case .bringHere:
            return Maintainer.bringHere(pid: x.pid, bundleID: x.bundleID, name: x.app, path: x.bundlePath)
        case .none:
            return (true, "nothing to do")
        }
    }
}

/// A command with a time limit (a hung helper must not hang MAINTENANCE).
@discardableResult
func runTimed(_ exe: String, _ args: [String], _ seconds: Double) -> (status: Int32, out: String) {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
    p.standardOutput = pipe; p.standardError = pipe
    var data = Data()
    let reader = DispatchQueue(label: "runTimed")
    let got = DispatchSemaphore(value: 0)
    do { try p.run() } catch { return (-1, "\(error)") }
    reader.async { data = pipe.fileHandleForReading.readDataToEndOfFile(); got.signal() }
    let end = Date().addingTimeInterval(seconds)
    while p.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.05) }
    if p.isRunning { p.terminate(); return (-2, "timed out after \(Int(seconds)) s") }
    _ = got.wait(timeout: .now() + 2)
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}
