// Maintenance.swift: the MAINTENANCE checks (v9, Marko 15.12.2026: "find the reason why things stop working and fix my
// computer and build this fixing skills inside my Clean Start ... a kind of button MAINTENANCE").
// PURE: Foundation only. It reads a picture of the Mac (MInputs, gathered by MaintenanceLive.swift or loaded from a JSON
// file) and says what is wrong, what it does to Marko, and what will be done (MFinding). It never touches anything, so the
// tests (tests/MaintenanceTests.swift, run by the GitHub workflow) feed it fake pictures.
import Foundation

// MARK: - The picture of the Mac

struct MProc: Codable, Equatable {
    var pid: Int32
    var name: String
    var bundleID: String = ""
    var bundlePath: String = ""   // the .app it belongs to; empty for a plain process
    var exe: String = ""
    var args: [String] = []       // argv[1...], given back when it is opened again
    var isApp: Bool = false       // a regular or menu-bar app (NSRunningApplication), not a plain process
    var rssMB: Double = 0
}

/// One read of one input event tap (CGGetEventTapList). Latencies in milliseconds. The figures are a recent, decaying
/// window, not since the tap began: read twice a few seconds apart and judge on both (LESSONS 22).
struct MTap: Codable, Equatable {
    var id: UInt32
    var pid: Int32
    var filter: Bool              // options == 0: an active tap, every event WAITS for it; listen-only taps never block
    var enabled: Bool
    var avgMs: Double
    var maxMs: Double
    var mask: UInt64              // eventsOfInterest
}

struct MWindow: Codable, Equatable {
    var pid: Int32
    var owner: String
    var name: String = ""
    var layer: Int
    var alpha: Double
    var x: Double, y: Double, w: Double, h: Double
}

struct MInputs: Codable {
    var taps: [[MTap]] = []                // several reads, oldest first
    var guarded: [Int32]? = nil            // v10: processes whose taps are kit tap-guard (~/.mantra/taps): a tap of theirs that is off is off on purpose
    var secureInputPID: Int32? = nil       // ioreg kCGSSessionSecureInputPID
    var windows: [MWindow] = []            // on screen, front to back
    var screens: [[Double]] = []           // [width, height] of every screen
    var guardFirst: String? = nil          // `guard status` JSON at the start of the run
    var guardLast: String? = nil           // and at its end
    var cpu: [[String: Double]] = []       // pid -> %CPU, two reads a few seconds apart
    var procs: [MProc] = []
    var hangChecked: Bool = false          // false when Clean Start has no Accessibility (the hang check needs it)
    var unresponsive: [Int32] = []         // apps that did not answer twice
    var memoryLevel: Int = 1               // kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical
    var diskFreeGB: Double = -1
    var diskTotalGB: Double = -1
    var frontPID: Int32? = nil
    var selfPID: Int32 = 0
    var taken: String = ""
    var loadAvg: [Double]? = nil           // 1, 5, 15 minutes (added 15.12.2026; optional so older pictures still load)
    var cpuCount: Int? = nil
    var frontElsewhere: [MWindow]? = nil   // the front app's normal windows NOT on screen (another Space or minimized), kCGWindowListOptionAll
}

struct MPolicy {
    var tapMs: Double = 50                 // an active tap holding events longer than this, in both last reads, is slow
    var cpuPct: Double = 150
    var diskGB: Double = 10
    var diskPct: Double = 5
    var fixWithoutAsking = false           // Marko's switch: browsers and other apps are fixed without the click too
}

// MARK: - What was found

enum AppClass: String, Codable { case own, protected, browser, system, other }
enum MSafety: String, Codable { case auto, ask, report }
enum MAction: String, Codable {
    case relaunch        // quit gently (then TERM), open again with the same arguments
    case forceRelaunch   // the app does not answer: quit, then KILL, open again
    case quitReopen      // a browser or other visible app: quit gently (then TERM, never KILL), open again
    case restartDock     // killall Dock (macOS brings it back at once)
    case restartFinder   // killall Finder
    case releaseGuard    // macro release-all
    case bringFront      // open -a the app: its windows come to the front (what fronted Firefox on 15.12.2026)
    case bringHere       // the app's window is on another Space: a NEW window here (Firefox by BiDi, others File > New Window
                         // through Macro Recorder's AX menu), never closing the old one
    case none
}

struct MFinding: Codable, Identifiable, Equatable {
    var id: String
    var check: String
    var app: String
    var pid: Int32
    var cls: AppClass
    var what: String       // what is wrong, in plain words
    var effect: String     // what it does to Marko
    var fix: String        // what will be done
    var safety: MSafety
    var action: MAction
    var bundleID: String = ""
    var bundlePath: String = ""
    var exe: String = ""
    var args: [String] = []
    var state: String = "found"   // found · fixed · failed · left · would
    var result: String = ""
}

enum Maint {
    /// Never quit without Marko's click, whatever the switch says: work with unsaved documents, his WhatsApp drafts, Claude,
    /// the terminals that run Claude sessions.
    static let protectedIDs = ["com.ableton.live", "com.blackmagic-design.DaVinciResolve", "com.apple.logic10",
                               "com.apple.FinalCut", "com.apple.mainstage", "com.avid.ProTools", "com.steinberg.",
                               "com.presonus.", "com.bitwig.", "com.cockos.reaper", "org.mozilla.firefox",
                               "com.anthropic.", "com.googlecode.iterm2", "com.apple.Terminal", "com.microsoft.VSCode",
                               "com.adobe.", "com.apple.dt.Xcode", "com.apple.iWork.", "com.microsoft.Word",
                               "com.microsoft.Excel", "com.microsoft.Powerpoint", "com.obsproject.obs-studio",
                               "com.vmix.", "com.apple.Photos"]
    static let protectedNames: Set<String> = ["Live", "DaVinci Resolve", "Resolve", "Logic Pro", "Firefox", "Claude",
                                              "Final Cut Pro", "Pro Tools", "Terminal", "iTerm2", "OBS"]
    static let browserIDs = ["com.google.Chrome", "com.brave.Browser", "com.apple.Safari", "com.microsoft.edgemac",
                             "company.thebrowser.Browser", "org.chromium.Chromium", "com.operasoftware.Opera",
                             "com.vivaldi.Vivaldi", "com.openai.atlas"]
    /// Window owners that sit above the windows by design.
    static let systemOverlayOwners: Set<String> = ["Window Server", "WindowServer", "Dock", "Control Centre", "Control Center",
                                                   "Notification Centre", "Notification Center", "SystemUIServer", "loginwindow",
                                                   "screencaptureui", "Spotlight", "TextInputMenuAgent", "Wallpaper",
                                                   "CursorUIViewService", "universalAccessAuthWarn", "AXVisualSupportAgent"]

    static func classify(_ p: MProc) -> AppClass {
        let b = p.bundleID
        if protectedIDs.contains(where: { b.hasPrefix($0) }) || protectedNames.contains(p.name) { return .protected }
        if b.hasPrefix("community.auroville.") || b.hasPrefix("com.mantra.") || p.name.contains("(Mantra)")
            || p.exe.contains("/Developer/") || p.bundlePath.contains("/Developer/") { return .own }
        if browserIDs.contains(where: { b.hasPrefix($0) }) { return .browser }
        if b.hasPrefix("com.apple.") || p.exe.hasPrefix("/System/") || p.exe.hasPrefix("/usr/") || p.exe.hasPrefix("/sbin/")
            || p.exe.hasPrefix("/bin/") || p.exe.hasPrefix("/Library/Apple/") || p.name == "kernel_task" { return .system }
        return .other
    }

    /// Who decides: Mantra's own apps are fixed at once; Live, Resolve, Logic, Firefox, Claude, terminals always ask;
    /// browsers and other apps ask unless Marko switched "fix without asking" on; Apple's own processes are only reported.
    static func safety(_ c: AppClass, _ p: MPolicy) -> MSafety {
        switch c {
        case .own: return .auto
        case .protected: return .ask
        case .browser, .other: return p.fixWithoutAsking ? .auto : .ask
        case .system: return .report
        }
    }

    /// What an event mask watches, in words.
    static func watches(_ mask: UInt64) -> String {
        func has(_ bits: [Int]) -> Bool { bits.contains { mask & (UInt64(1) << UInt64($0)) != 0 } }
        var w: [String] = []
        if has([10, 11, 12]) { w.append("keys") }
        if has([1, 2, 3, 4, 25, 26]) { w.append("clicks") }
        if has([5, 6, 7, 27]) { w.append("mouse moves") }
        if has([22]) { w.append("scrolling") }
        if w.isEmpty { return "input" }
        return w.count == 1 ? w[0] : w.dropLast().joined(separator: ", ") + " and " + w.last!
    }

    static func ms(_ v: Double) -> String { v >= 10 ? "\(Int(v.rounded())) ms" : String(format: "%.1f ms", v) }

    static func guardHeld(_ json: String?) -> (held: Bool, owner: String, text: String) {
        guard let j = json, let d = try? JSONSerialization.jsonObject(with: Data(j.utf8)) as? [String: Any] else { return (false, "", "") }
        let lock = (d["lock"] as? String ?? "off").lowercased()
        let held = !(lock == "off" || lock.isEmpty || lock == "refused" || lock == "false")
        return (held, d["owner"] as? String ?? "", d["text"] as? String ?? "")
    }

    /// Two taps with the same delay in the same read: the events arrive late BEFORE either watcher sees them (Marko's master,
    /// 15.12.2026 08:14: Macro Recorder 1558 ms and G815 Lights 1565 ms, the same in every read, even right after a fresh
    /// relaunch of G815 Lights). Within 1 % or 2 ms counts as the same (the morning's 1343 / 1358 ms are 1.1 % apart: their own).
    static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= max(2, 0.01 * max(a, b)) }

    /// Programs that sit between the keyboard or mouse and macOS, or that post events of their own.
    static let inputMiddlemen: [(match: String, words: String)] = [
        ("pqrs", "Karabiner (virtual keyboard driver)"), ("karabiner", "Karabiner (virtual keyboard driver)"),
        ("konductor", "Kensington Konnect / Konductor (trackball driver)"), ("kensington", "Kensington Konnect / Konductor (trackball driver)"),
        ("lghub", "Logitech G HUB"), ("g hub", "Logitech G HUB"), ("logioptions", "Logi Options+"), ("logi options", "Logi Options+"),
        ("bettertouchtool", "BetterTouchTool"), ("steermouse", "SteerMouse"), ("usboverdrive", "USB Overdrive"),
        ("hammerspoon", "Hammerspoon"), ("keyboard maestro engine", "Keyboard Maestro Engine"), ("unnaturalscroll", "UnnaturalScrollWheels"),
        ("mos.app", "Mos (scrolling)"), ("linearmouse", "LinearMouse")]

    /// Everything upstream of the taps worth looking at, in plain words.
    static func upstream(_ i: MInputs) -> [String] {
        var w: [String] = []
        var named = Set<String>()
        for p in i.procs {
            let hay = (p.name + " " + p.bundleID + " " + p.exe).lowercased()
            for m in inputMiddlemen where hay.contains(m.match) && !named.contains(m.words) {
                named.insert(m.words)
                w.append("\(m.words) is running")
            }
        }
        let g1 = guardHeld(i.guardFirst), g2 = guardHeld(i.guardLast)
        if g1.held || g2.held { w.append("Macro Recorder's guard was held during the check (it swallows keys and replays them later)") }
        if let c = i.cpu.last {
            for p in i.procs where ["WindowServer", "coreaudiod", "hidd", "kernel_task"].contains(p.name) || p.exe.hasSuffix("/WindowServer") {
                if let v = c[String(p.pid)], v >= 60 { w.append("\(p.name) at \(Int(v.rounded()))% CPU") }
            }
        }
        if let l = i.loadAvg?.first, let n = i.cpuCount, n > 0, l >= Double(n) * 0.8 {
            w.append(String(format: "the Mac is loaded (load %.1f on %d cores)", l, n))
        }
        return w
    }

    static func relaunchWords(_ p: MProc) -> String {
        p.args.isEmpty ? "quit it and open it again" : "quit it and open it again with the same arguments (\(p.args.joined(separator: " ")))"
    }

    // MARK: diagnose

    static func diagnose(_ i: MInputs, _ pol: MPolicy) -> (findings: [MFinding], notes: [String]) {
        var out: [MFinding] = []
        var notes: [String] = []
        var byPid: [Int32: MProc] = [:]
        for p in i.procs { byPid[p.pid] = p }
        func proc(_ pid: Int32) -> MProc? { byPid[pid] }
        func make(_ id: String, _ check: String, _ p: MProc, what: String, effect: String, fix: String,
                  safety: MSafety, action: MAction) -> MFinding {
            MFinding(id: id, check: check, app: p.name, pid: p.pid, cls: classify(p), what: what, effect: effect, fix: fix,
                     safety: safety, action: safety == .report ? .none : action, bundleID: p.bundleID,
                     bundlePath: p.bundlePath, exe: p.exe, args: p.args)
        }

        // 1. Machine guard of Macro Recorder left held (checked first: while it is held, nothing else can be tried by hand).
        let g1 = guardHeld(i.guardFirst), g2 = guardHeld(i.guardLast)
        if g1.held && g2.held {
            let mr = i.procs.first { $0.bundleID == "community.auroville.macrorecorder" }
                ?? MProc(pid: 0, name: "Macro Recorder (Mantra)", bundleID: "community.auroville.macrorecorder")
            out.append(make("guard", "input guard held", mr,
                            what: "Macro Recorder's input guard is held\(g2.owner.isEmpty ? "" : " by \(g2.owner)")\(g2.text.isEmpty ? "" : " (\(g2.text))") and stayed held through the whole check.",
                            effect: "Your keys and clicks are swallowed while it is held.",
                            fix: "release it (macro release-all).", safety: .auto, action: .releaseGuard))
        }

        // 2. Slow or dead input event taps.
        if let last = i.taps.last {
            let prev = i.taps.count >= 2 ? i.taps[i.taps.count - 2] : last
            var seen = Set<Int32>()
            // Slow in both reads; then the ones with the same delay as another are one upstream delay, not their fault.
            let slow = last.filter { t in
                guard t.filter, t.enabled, t.pid != i.selfPID, proc(t.pid) != nil, t.avgMs >= pol.tapMs else { return false }
                let b = prev.first { $0.id == t.id } ?? t
                return b.enabled && b.avgMs >= pol.tapMs
            }
            let shared = slow.filter { t in slow.contains { o in o.pid != t.pid && same(o.avgMs, t.avgMs) && same((prev.first { $0.id == o.id } ?? o).avgMs, (prev.first { $0.id == t.id } ?? t).avgMs) } }
            if shared.count >= 2 {
                let names = shared.compactMap { proc($0.pid)?.name }
                let up = upstream(i)
                shared.forEach { seen.insert($0.pid) }
                let lead = shared[0]
                out.append(MFinding(id: "tapshared", check: "input arrives late", app: names.joined(separator: " and "), pid: 0, cls: .system,
                                    what: "\(names.joined(separator: " and ")) show the same delay, about \(ms(lead.avgMs)) (highest \(ms(shared.map { $0.maxMs }.max() ?? 0))), in every read: your keys and clicks already arrive late, before any of them sees them.",
                                    effect: "Every click and key is late everywhere: windows do not come forward, clicks seem lost. Restarting these apps does not help.",
                                    fix: "nothing automatic. Look upstream: " + (up.isEmpty ? "no input driver or load found; unplug and plug the keyboard and the trackball, then restart the Mac if it stays." : up.joined(separator: "; ") + ". Quit or unplug them one at a time and run MAINTENANCE again."),
                                    safety: .report, action: .none))
            }
            for t in last where t.filter && t.pid != i.selfPID {
                guard let p = proc(t.pid), !seen.contains(t.pid) else { continue }
                let before = prev.first { $0.id == t.id } ?? t
                let c = classify(p)
                if t.enabled && before.enabled && t.avgMs >= pol.tapMs && before.avgMs >= pol.tapMs {
                    seen.insert(t.pid)
                    // v10 (15.12.2026): told, never acted on. macOS counts this figure from the events' own stamps; it showed
                    // seconds on watchers that took microseconds (LESSONS 27), so no app is quit because of it.
                    out.append(make("tap.\(t.pid)", "slow input tap", p,
                                    what: "macOS says \(watches(t.mask)) pass \(p.name)'s watch after about \(ms(t.avgMs)) (highest \(ms(t.maxMs))). This figure alone does not prove that \(p.name) is the cause.",
                                    effect: "If \(watches(t.mask) == "keys" ? "keys" : "clicks and keys") really feel late, \(p.name) is one of the apps they wait for.",
                                    fix: "nothing automatic. If your input is late, quit \(p.name) yourself and see whether it gets better.",
                                    safety: .report, action: .none))
                } else if !t.enabled && !before.enabled && c != .system && !(i.guarded ?? []).contains(t.pid) {
                    seen.insert(t.pid)
                    let s = c == .own ? MSafety.auto : MSafety.report
                    out.append(make("tapoff.\(t.pid)", "input tap switched off", p,
                                    what: "macOS switched off \(p.name)'s watch on your \(watches(t.mask)) (it answered too slowly or lost its permission).",
                                    effect: "Its shortcuts and hotkeys no longer work.",
                                    fix: s == .auto ? relaunchWords(p) + "." : "nothing; quit and open \(p.name) yourself if you need its shortcuts.",
                                    safety: s, action: .relaunch))
                }
            }
        }

        // 3. Secure Input left on.
        if let sp = i.secureInputPID, sp > 0 {
            if let p = proc(sp) {
                if p.name != "loginwindow" && p.pid != i.selfPID {
                    var s = safety(classify(p), pol)
                    if s == .report { s = .ask }
                    if i.frontPID == sp && classify(p) != .own { s = .ask }   // he may be typing a password there right now
                    out.append(make("secure.\(sp)", "Secure Input on", p,
                                    what: "\(p.name) has switched macOS Secure Input on and keeps it on (a password field it did not let go of).",
                                    effect: "Every app that listens to the keyboard goes blind: Ableton zoom keys, Macro Recorder, dictation hotkeys.",
                                    fix: "quit \(p.name) gently (tabs and windows are saved) and open it again.",
                                    safety: s, action: .quitReopen))
                }
            } else {
                notes.append("Secure Input is held by process \(sp), which is gone; logging out and in clears it.")
            }
        }

        // 4. Invisible (or stuck) big windows above everything.
        let smallest = i.screens.map { $0.count == 2 ? $0[0] * $0[1] : 0 }.filter { $0 > 0 }.min() ?? 0
        var overlayPids = Set<Int32>()
        for w in i.windows where w.layer > 0 && w.layer < 1000 && !systemOverlayOwners.contains(w.owner) && w.pid != i.selfPID {
            guard smallest > 0, w.w * w.h >= 0.5 * smallest, let p = proc(w.pid), !overlayPids.contains(w.pid) else { continue }
            let c = classify(p)
            guard w.alpha <= 0.05 || c == .own else { continue }
            overlayPids.insert(w.pid)
            let s = c == .system ? MSafety.report : safety(c, pol)
            out.append(make("overlay.\(w.pid)", "window over the screen", p,
                            what: "\(p.name) keeps a \(w.alpha <= 0.05 ? "see-through" : "") window of \(Int(w.w)) x \(Int(w.h)) above all windows (level \(w.layer)\(w.name.isEmpty ? "" : ", \"\(w.name)\"")).",
                            effect: "Clicks can land on it instead of the window under it.",
                            fix: s == .report ? "nothing (an Apple process)." : (c == .own ? relaunchWords(p) + " (its overlay goes with it)." : "quit \(p.name) and open it again."),
                            safety: s, action: c == .own ? .relaunch : .quitReopen))
        }

        // 4b. The app in front cannot be seen (Marko, 15.12.2026: Firefox in front, its window behind a full-height Claude window).
        if let fp = i.frontPID, fp != i.selfPID, let front = proc(fp) {
            let normal = i.windows.filter { $0.layer == 0 && $0.pid != i.selfPID && $0.alpha > 0.05 && $0.w >= 100 && $0.h >= 100 && !systemOverlayOwners.contains($0.owner) }
            let mine = normal.filter { $0.pid == fp }
            let maxH = i.screens.map { $0.count == 2 ? $0[1] : 0 }.max() ?? 0
            func covered(_ w: MWindow) -> MWindow? {
                guard let k = normal.firstIndex(of: w) else { return nil }
                return normal[..<k].first { c in
                    guard c.pid != w.pid else { return false }
                    let ix = max(0, min(c.x + c.w, w.x + w.w) - max(c.x, w.x)), iy = max(0, min(c.y + c.h, w.y + w.h) - max(c.y, w.y))
                    return ix * iy >= 0.95 * w.w * w.h
                }
            }
            if let top = normal.first, top.pid != fp, !front.name.isEmpty {
                if mine.isEmpty, let away = i.frontElsewhere, !away.isEmpty {
                    out.append(make("elsewhere.\(fp)", "app in front is on another desktop", front,
                                    what: "\(front.name) is the app in front, but \(away.count == 1 ? "its window\(away[0].name.isEmpty ? "" : " \"\(away[0].name)\"") is" : "its \(away.count) windows are") on another desktop (Space) or minimized; the window you see on top is \(top.owner)'s.",
                                    effect: "Clicking \(front.name) in the Dock or open -a makes it the front app but shows nothing on this desktop.",
                                    fix: "bring it here: open a NEW \(front.name) window on this desktop (\(front.bundleID == "org.mozilla.firefox" ? "WebDriver BiDi" : "un-minimize, else File > New Window through Macro Recorder")); the old window is never closed.",
                                    safety: .ask, action: .bringHere))
                } else if mine.isEmpty {
                    if !front.bundlePath.isEmpty && front.isApp {
                        out.append(make("front.\(fp)", "app in front has no window", front,
                                        what: "\(front.name) is the app in front but has no window on screen; the window you see on top is \(top.owner)'s.",
                                        effect: "Keys go to \(front.name) while you look at \(top.owner); clicks seem to do nothing the first time.",
                                        fix: "bring \(top.owner) to the front.", safety: .ask, action: .bringFront))
                        if let tp = proc(top.pid) { out[out.count - 1].bundlePath = tp.bundlePath; out[out.count - 1].bundleID = tp.bundleID; out[out.count - 1].app = tp.name; out[out.count - 1].pid = tp.pid }
                    }
                } else if mine.allSatisfy({ covered($0) != nil }), let cover = covered(mine[0]) {
                    let tall = maxH > 0 && cover.h >= 0.9 * maxH ? "full-height " : ""
                    out.append(make("hidden.\(fp)", "app in front is hidden", front,
                                    what: "\(front.name) is the app in front, but its window\(mine.count == 1 ? " lies" : "s lie") behind a \(tall)\(cover.owner) window.",
                                    effect: "You type into \(front.name) and cannot see it; it looks as if \(front.name) will not come forward.",
                                    fix: "bring \(front.name)'s windows to the front (open -a, what worked on 15.12.2026).", safety: .auto, action: .bringFront))
                }
            }
        }

        // 5. Apps that do not answer.
        if !i.hangChecked {
            notes.append("Hung apps were not checked: Clean Start needs Accessibility (System Settings > Privacy & Security > Accessibility) to ask apps if they answer.")
        }
        for pid in i.unresponsive where pid != i.selfPID {
            guard let p = proc(pid) else { continue }
            let c = classify(p)
            let front = i.frontPID == pid ? " It is the app in front." : ""
            if p.bundleID == "com.apple.dock" || p.name == "Dock" {
                out.append(make("hung.\(pid)", "app not answering", p, what: "The Dock does not answer.\(front)",
                                effect: "Switching apps, Mission Control and the Dock itself are stuck.",
                                fix: "restart the Dock (macOS brings it back at once).", safety: .auto, action: .restartDock))
            } else if p.bundleID == "com.apple.finder" {
                out.append(make("hung.\(pid)", "app not answering", p, what: "Finder does not answer.\(front)",
                                effect: "The desktop, file windows and Open/Save may hang.",
                                fix: "restart Finder (its windows come back).", safety: .auto, action: .restartFinder))
            } else if p.bundleID == "com.cocoatech.PathFinder" {
                out.append(make("hung.\(pid)", "app not answering", p, what: "Path Finder does not answer.\(front)",
                                effect: "Its desktop and folders do not react to clicks.",
                                fix: "force Path Finder to quit and open it again.", safety: .auto, action: .forceRelaunch))
            } else {
                let s = c == .system ? MSafety.report : (c == .own ? MSafety.auto : MSafety.ask)
                out.append(make("hung.\(pid)", "app not answering", p, what: "\(p.name) does not answer (asked twice).\(front)",
                                effect: "Its windows do not react, and while it is in front clicks seem to do nothing.",
                                fix: s == .report ? "nothing (an Apple process); restart the Mac if it stays." : "force it to quit and open it again\(c == .own ? "" : " (unsaved work in it is lost)").",
                                safety: s, action: .forceRelaunch))
            }
        }

        // 6. Runaway CPU (both reads).
        if i.cpu.count >= 2 {
            let a = i.cpu[0], b = i.cpu[i.cpu.count - 1]
            for (k, v2) in b {
                guard let v1 = a[k], let pid = Int32(k), pid != i.selfPID, v1 >= pol.cpuPct, v2 >= pol.cpuPct, let p = proc(pid) else { continue }
                let c = classify(p)
                let auto = c == .own && p.isApp
                out.append(make("cpu.\(pid)", "runaway CPU", p,
                                what: "\(p.name) uses \(Int(v2.rounded()))% CPU (\(Int(v1.rounded()))% a few seconds before).",
                                effect: "The Mac runs hot and everything else gets slower.",
                                fix: auto ? relaunchWords(p) + "." : "nothing; quit it yourself if it is not doing work you asked for.",
                                safety: auto ? .auto : .report, action: .relaunch))
            }
        }

        // 7. Memory pressure.
        if i.memoryLevel >= 2 {
            let top = i.procs.sorted { $0.rssMB > $1.rssMB }.prefix(3).map { "\($0.name) \(Int($0.rssMB)) MB" }.joined(separator: ", ")
            out.append(MFinding(id: "memory", check: "memory pressure", app: "macOS", pid: 0, cls: .system,
                                what: "Memory pressure is \(i.memoryLevel >= 4 ? "critical" : "high").",
                                effect: "Apps swap to disk and pause; clicks feel late.",
                                fix: "nothing automatic; the biggest users now: \(top). Quit what you do not need.",
                                safety: .report, action: .none))
        }

        // 8. Full disk.
        if i.diskFreeGB >= 0, i.diskTotalGB > 0 {
            let pct = i.diskFreeGB / i.diskTotalGB * 100
            if i.diskFreeGB < pol.diskGB || pct < pol.diskPct {
                out.append(MFinding(id: "disk", check: "disk almost full", app: "macOS", pid: 0, cls: .system,
                                    what: "Only \(Int(i.diskFreeGB.rounded())) GB free on the start disk (\(String(format: "%.1f", pct))%).",
                                    effect: "Apps cannot save, swap cannot grow, updates fail.",
                                    fix: "nothing automatic; free some space (Mac Cleaner, old renders, Downloads).",
                                    safety: .report, action: .none))
            }
        }
        return (out, notes)
    }

    /// The plain report at the end: found, fixed, left.
    static func report(_ f: [MFinding], notes: [String], dry: Bool, taken: String) -> String {
        var l: [String] = ["MAINTENANCE \(taken)\(dry ? " (dry run: nothing was changed)" : "")"]
        if f.isEmpty { l.append("Nothing wrong found.") }
        for (n, x) in f.enumerated() {
            l.append("\(n + 1). [\(x.check)] \(x.what)")
            l.append("   What it does to you: \(x.effect)")
            let how = x.safety == .auto ? "safe, done without asking" : (x.safety == .ask ? "needs your click" : "only reported")
            l.append("   \(dry || x.state == "found" || x.state == "would" ? "Would do" : "Do"): \(x.fix) (\(how))")
            if !x.result.isEmpty { l.append("   \(x.state.uppercased()): \(x.result)") }
        }
        for n in notes { l.append("Note: \(n)") }
        let fixed = f.filter { $0.state == "fixed" }.count, failed = f.filter { $0.state == "failed" }.count
        let left = f.filter { $0.state != "fixed" }.count
        l.append("Found \(f.count), fixed \(fixed)\(failed > 0 ? ", failed \(failed)" : ""), left \(left).")
        return l.joined(separator: "\n")
    }
}
