// MaintenanceTests.swift: the MAINTENANCE checks on fake pictures of the Mac (no live reading, no quitting).
// Built and run ONLY by the GitHub workflow, together with app/Maintenance.swift:
//   swiftc -parse-as-library -o build/maint-tests app/Maintenance.swift tests/MaintenanceTests.swift && build/maint-tests
import Foundation

var failures = 0
var passed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failures += 1; print("FAIL line \(line): \(what)") }
}

// The apps of 15.12.2026
let macro = MProc(pid: 8156, name: "Macro Recorder (Mantra)", bundleID: "community.auroville.macrorecorder",
                  bundlePath: "/Applications/Macro Recorder (Mantra).app", isApp: true)
let assistant = MProc(pid: 65401, name: "Ableton Live Assistant (Mantra)", bundleID: "community.auroville.abletonliveactions",
                      bundlePath: "/Applications/Ableton Live Assistant (Mantra).app", isApp: true)
let g815 = MProc(pid: 61984, name: "G815 Lights", bundleID: "community.auroville.g815lights",
                 bundlePath: "/Users/markobosko/Developer/G815_LIGHTS/build/G815 Lights.app", args: ["--background"], isApp: true)
let live = MProc(pid: 700, name: "Live", bundleID: "com.ableton.live", bundlePath: "/Applications/Ableton Live 12 Suite.app", isApp: true)
let chrome = MProc(pid: 900, name: "Google Chrome", bundleID: "com.google.Chrome", bundlePath: "/Applications/Google Chrome.app", isApp: true)
let firefox = MProc(pid: 901, name: "Firefox", bundleID: "org.mozilla.firefox", bundlePath: "/Applications/Firefox.app", isApp: true)
let kensington = MProc(pid: 510, name: "KensingtonKonductor-TB", bundleID: "com.kensington.konductor", isApp: true)
let uad = MProc(pid: 388, name: "universalaccessd", exe: "/usr/sbin/universalaccessd")
let dock = MProc(pid: 9808, name: "Dock", bundleID: "com.apple.dock", exe: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock", isApp: true)
let pathFinder = MProc(pid: 531, name: "Path Finder", bundleID: "com.cocoatech.PathFinder", bundlePath: "/Applications/Path Finder.app", isApp: true)
let loginwindow = MProc(pid: 150, name: "loginwindow", bundleID: "com.apple.loginwindow", exe: "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow", isApp: true)
let me = MProc(pid: 4242, name: "Clean Start (Mantra)", bundleID: "com.mantra.cleanstart", isApp: true)
let python = MProc(pid: 5000, name: "python3.12", exe: "/opt/homebrew/bin/python3.12", rssMB: 3000)
let all = [macro, assistant, g815, live, chrome, firefox, kensington, uad, dock, pathFinder, loginwindow, me, python]

func tap(_ id: UInt32, _ p: MProc, avg: Double, max: Double = 0, filter: Bool = true, enabled: Bool = true, mask: UInt64 = 0x1c00) -> MTap {
    MTap(id: id, pid: p.pid, filter: filter, enabled: enabled, avgMs: avg, maxMs: max == 0 ? avg : max, mask: mask)
}
func base() -> MInputs {
    var i = MInputs()
    i.procs = all
    i.selfPID = me.pid
    i.screens = [[2560, 1440], [1512, 982]]
    i.hangChecked = true
    i.diskFreeGB = 400; i.diskTotalGB = 2000
    i.taken = "test"
    return i
}
func ids(_ f: [MFinding]) -> [String] { f.map { $0.id }.sorted() }
let pol = MPolicy()
let polYes: MPolicy = { var p = MPolicy(); p.fixWithoutAsking = true; return p }()

func runAll() {
    // 1. The case of 15.12.2026: three of his own apps hold every event (two reads, both slow).
    do {
        var i = base()
        let r1 = [tap(1, macro, avg: 1343, mask: 0x4c00), tap(2, assistant, avg: 1358, max: 283_000, mask: 0x2000c0a), tap(3, g815, avg: 2625, mask: 0x5c00),
                  tap(4, kensington, avg: 0, filter: false, enabled: false), tap(5, uad, avg: 0, filter: false)]
        i.taps = [r1, r1]
        let (f, _) = Maint.diagnose(i, pol)
        check(ids(f) == ["tap.61984", "tap.65401", "tap.8156"], "three slow own taps found, got \(ids(f))")
        check(f.allSatisfy { $0.safety == .report && $0.action == MAction.none && $0.cls == .own }, "v10: a slow figure is told, no app is quit for it")
        let a = f.first { $0.pid == assistant.pid }!
        check(a.what.contains("keys and clicks") && a.what.contains("1358 ms") && a.what.contains("283000 ms"), "plain words name what it watches and how long: \(a.what)")
        check(a.effect.contains("clicks and keys"), "effect for a click watcher")
        let g = f.first { $0.pid == g815.pid }!
        check(g.fix.hasPrefix("nothing automatic"), "nothing automatic: \(g.fix)")
        check(g.bundlePath.hasSuffix("G815 Lights.app"), "relaunch path kept")
        let m = f.first { $0.pid == macro.pid }!
        check(m.effect.hasPrefix("If keys really"), "keys-only watcher says keys: \(m.effect)")
    }

    // 2. Slow only in the last read (it is recovering) or only in the first: no finding. Exactly at the threshold: found.
    do {
        var i = base()
        i.taps = [[tap(1, macro, avg: 0.2)], [tap(1, macro, avg: 300)]]
        check(Maint.diagnose(i, pol).findings.isEmpty, "slow only in the last read is not acted on")
        i.taps = [[tap(1, macro, avg: 300)], [tap(1, macro, avg: 12)]]
        check(Maint.diagnose(i, pol).findings.isEmpty, "a tap that came back under the threshold is healthy")
        i.taps = [[tap(1, macro, avg: 50)], [tap(1, macro, avg: 50)]]
        check(ids(Maint.diagnose(i, pol).findings) == ["tap.8156"], "50 ms in both reads is slow")
        i.taps = [[tap(1, macro, avg: 400, filter: false)], [tap(1, macro, avg: 400, filter: false)]]
        check(Maint.diagnose(i, pol).findings.isEmpty, "a listen-only tap never blocks, never acted on")
        i.taps = [[tap(1, me, avg: 900)], [tap(1, me, avg: 900)]]
        check(Maint.diagnose(i, pol).findings.isEmpty, "Clean Start never fixes itself")
        i.taps = [[tap(9, MProc(pid: 1, name: "gone"), avg: 900)], [tap(9, MProc(pid: 1, name: "gone"), avg: 900)]]
        check(Maint.diagnose(i, pol).findings.isEmpty, "a tap whose process is gone is skipped")
    }

    // 3. The same for every class of app, with the switch on too: a slow figure is only reported.
    do {
        var i = base()
        let r = [tap(1, live, avg: 200), tap(2, uad, avg: 300), tap(3, kensington, avg: 400)]
        i.taps = [r, r]
        let f = Maint.diagnose(i, pol).findings
        check(f.first { $0.pid == uad.pid }?.safety == .report && f.first { $0.pid == uad.pid }?.action == MAction.none, "Apple process: report only, no action")
        check(f.count == 3 && f.allSatisfy { $0.safety == .report && $0.action == MAction.none }, "all three reported only")
        let f2 = Maint.diagnose(i, polYes).findings
        check(f2.count == 3 && f2.allSatisfy { $0.safety == .report && $0.action == MAction.none }, "reported only, with fix without asking too")
        check(Maint.safety(.protected, polYes) == .ask && Maint.safety(.other, polYes) == .auto && Maint.safety(.other, pol) == .ask, "who decides, for the other checks")
    }

    // 4. A filter tap that macOS switched off: own app relaunched, other only reported; listen-only ignored.
    do {
        var i = base()
        let r = [tap(1, macro, avg: 0, enabled: false), tap(2, kensington, avg: 0, enabled: false), tap(3, chrome, avg: 0, filter: false, enabled: false)]
        i.taps = [r, r]
        let f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["tapoff.510", "tapoff.8156"], "switched-off filter taps found: \(ids(f))")
        check(f.first { $0.pid == macro.pid }?.safety == .auto, "own: relaunched")
        check(f.first { $0.pid == kensington.pid }?.safety == .report, "other: reported")
        i.guarded = [macro.pid]
        check(ids(Maint.diagnose(i, pol).findings) == ["tapoff.510"], "v10: a tap-guard app switches its tap off on purpose: healthy")
    }

    // 5. Secure Input.
    do {
        var i = base()
        i.secureInputPID = chrome.pid
        i.frontPID = firefox.pid
        var f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["secure.900"] && f[0].safety == .ask && f[0].action == .quitReopen, "Chrome holding Secure Input: asks, quit and reopen")
        check(f[0].effect.contains("Ableton zoom keys"), "says what it does to him")
        f = Maint.diagnose(i, polYes).findings
        check(f[0].safety == .auto, "with the switch on, a browser in the background is fixed at once")
        i.frontPID = chrome.pid
        f = Maint.diagnose(i, polYes).findings
        check(f[0].safety == .ask, "the app in front asks even with the switch (he may be typing a password)")
        i.secureInputPID = firefox.pid
        f = Maint.diagnose(i, polYes).findings
        check(f[0].safety == .ask, "Firefox always asks (WhatsApp drafts)")
        i.secureInputPID = loginwindow.pid
        check(Maint.diagnose(i, pol).findings.isEmpty, "the login window (screen locked) is normal")
        i.secureInputPID = 31337
        let (f3, n3) = Maint.diagnose(i, pol)
        check(f3.isEmpty && n3.contains { $0.contains("31337") }, "a holder that is gone becomes a note")
    }

    // 6. Windows over the screen.
    do {
        var i = base()
        i.windows = [
            MWindow(pid: pathFinder.pid, owner: "Path Finder", layer: -2147483623, alpha: 1, x: 0, y: 0, w: 2560, h: 1440),  // its desktop: normal
            MWindow(pid: dock.pid, owner: "Dock", layer: 20, alpha: 1, x: 0, y: 0, w: 2560, h: 1440),                        // the Dock: normal
            MWindow(pid: macro.pid, owner: "Macro Recorder (Mantra)", name: "spotlight", layer: 101, alpha: 0, x: 0, y: 0, w: 2560, h: 1440),
            MWindow(pid: assistant.pid, owner: "Ableton Live Assistant (Mantra)", layer: 25, alpha: 1, x: 3492, y: 458, w: 72, h: 37), // menu bar item
            MWindow(pid: kensington.pid, owner: "KensingtonKonductor-TB", layer: 3, alpha: 1, x: 0, y: 0, w: 2560, h: 1440),  // visible, other: not ours to judge
            MWindow(pid: chrome.pid, owner: "Google Chrome", layer: 8, alpha: 0.01, x: 0, y: 0, w: 1512, h: 982),             // see-through, other
        ]
        let f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["overlay.8156", "overlay.900"], "two overlays found: \(ids(f))")
        check(f.first { $0.pid == macro.pid }?.safety == .auto && f.first { $0.pid == macro.pid }?.action == .relaunch, "own overlay: relaunched")
        check(f.first { $0.pid == chrome.pid }?.safety == .ask && f.first { $0.pid == chrome.pid }?.action == .quitReopen, "other overlay: asks")
    }

    // 7. The guard.
    do {
        var i = base()
        let free = #"{"ended": "holder-gone", "lock": "off", "owner": "", "text": "Firefox open", "version": 52}"#
        let held = #"{"lock": "on", "owner": "claude-worker", "text": "typing", "version": 52}"#
        check(!Maint.guardHeld(free).held && Maint.guardHeld(held).held && !Maint.guardHeld(nil).held && !Maint.guardHeld("garbage").held, "guard JSON read")
        i.guardFirst = held; i.guardLast = held
        let f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["guard"] && f[0].action == .releaseGuard && f[0].safety == .auto && f[0].what.contains("claude-worker"), "held through the check: released")
        i.guardLast = free
        check(Maint.diagnose(i, pol).findings.isEmpty, "a lease that ended during the check is left alone")
    }

    // 8. Apps that do not answer.
    do {
        var i = base()
        i.unresponsive = [dock.pid, live.pid, pathFinder.pid, macro.pid, uad.pid]
        i.frontPID = pathFinder.pid
        let f = Maint.diagnose(i, pol).findings
        check(f.first { $0.pid == dock.pid }?.action == .restartDock && f.first { $0.pid == dock.pid }?.safety == .auto, "Dock: restarted")
        check(f.first { $0.pid == live.pid }?.safety == .ask, "Live: asks before a force quit")
        check(f.first { $0.pid == pathFinder.pid }?.action == .forceRelaunch && f.first { $0.pid == pathFinder.pid }!.what.contains("in front"), "Path Finder: force relaunch, says it is in front")
        check(f.first { $0.pid == macro.pid }?.safety == .auto, "own app: fixed")
        check(f.first { $0.pid == uad.pid }?.safety == .report, "Apple process: reported")
        i.hangChecked = false; i.unresponsive = []
        check(Maint.diagnose(i, pol).notes.contains { $0.contains("Accessibility") }, "no Accessibility: says the hang check was not made")
    }

    // 9. CPU, memory, disk.
    do {
        var i = base()
        i.cpu = [["8156": 220, "5000": 400, "700": 90], ["8156": 210, "5000": 390, "700": 300]]
        let f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["cpu.5000", "cpu.8156"], "runaway CPU in both reads: \(ids(f))")
        check(f.first { $0.pid == macro.pid }?.safety == .auto, "own app: relaunched")
        check(f.first { $0.pid == python.pid }?.safety == .report, "a plain process: reported only")
        i.cpu = []
        i.memoryLevel = 4
        i.diskFreeGB = 6
        let f2 = Maint.diagnose(i, pol).findings
        check(ids(f2) == ["disk", "memory"], "memory and disk reported: \(ids(f2))")
        check(f2.first { $0.id == "memory" }!.fix.contains("python3.12 3000 MB"), "names the biggest memory users")
        check(f2.allSatisfy { $0.safety == .report && $0.action == MAction.none }, "never acted on")
        i.diskFreeGB = 90; i.diskTotalGB = 2000; i.memoryLevel = 1
        check(ids(Maint.diagnose(i, pol).findings) == ["disk"], "under 5% free is reported")
    }

    // 9b. The same delay in two taps (master, 15.12.2026 08:14): upstream, not their fault; never relaunched.
    do {
        var i = base()
        let coreaudio = MProc(pid: 201, name: "coreaudiod", exe: "/usr/sbin/coreaudiod")
        i.procs.append(coreaudio)
        i.cpu = [["201": 92], ["201": 90.2]]
        i.loadAvg = [9.0, 12.4, 12.9]; i.cpuCount = 10
        i.taps = [[tap(1, macro, avg: 1558, max: 2466), tap(3, g815, avg: 1565, max: 7732)], [tap(1, macro, avg: 570.3, max: 3857), tap(3, g815, avg: 570.0, max: 3857)]]
        let f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["tapshared"], "one shared-delay finding, no relaunch: \(ids(f))")
        let x = f[0]
        check(x.safety == .report && x.action == MAction.none, "upstream: reported, nothing quit")
        check(x.what.contains("Macro Recorder (Mantra) and G815 Lights") && x.what.contains("570 ms"), "names both and the delay: \(x.what)")
        check(x.fix.contains("Kensington") && x.fix.contains("coreaudiod at 90% CPU") && x.fix.contains("load 9.0 on 10 cores"), "upstream suspects: \(x.fix)")
        // one shared pair plus one slow on its own: the third is still its own finding
        i.taps = [[tap(1, macro, avg: 570.3), tap(3, g815, avg: 570.0), tap(2, assistant, avg: 835, mask: 0x2000c0a)],
                  [tap(1, macro, avg: 570.3), tap(3, g815, avg: 570.0), tap(2, assistant, avg: 835, mask: 0x2000c0a)]]
        check(ids(Maint.diagnose(i, pol).findings) == ["tap.65401", "tapshared"], "mixed: \(ids(Maint.diagnose(i, pol).findings))")
        // the morning's figures are 1.1 % apart: each app's own
        i.taps = [[tap(1, macro, avg: 1343), tap(2, assistant, avg: 1358)], [tap(1, macro, avg: 1343), tap(2, assistant, avg: 1358)]]
        check(ids(Maint.diagnose(i, pol).findings) == ["tap.65401", "tap.8156"], "1343 / 1358 are not the same delay")
        check(Maint.same(1558, 1565) && Maint.same(570.3, 570.0) && !Maint.same(1343, 1358) && Maint.same(0.4, 1.9), "same()")
    }

    // 9c. The app in front cannot be seen.
    do {
        let claude = MProc(pid: 94803, name: "Claude", bundleID: "com.anthropic.claudefordesktop", bundlePath: "/Applications/Claude.app", isApp: true)
        var i = base()
        i.procs.append(claude)
        i.frontPID = firefox.pid
        // what the master saw: Claude 976 wide over Firefox 2560 wide: Firefox can be seen, nothing to do
        i.windows = [MWindow(pid: claude.pid, owner: "Claude", name: "Claude", layer: 0, alpha: 1, x: -12, y: 28, w: 976, h: 1415),
                     MWindow(pid: firefox.pid, owner: "Firefox", name: "WhatsApp", layer: 0, alpha: 1, x: 0, y: 25, w: 2560, h: 1415)]
        check(Maint.diagnose(i, pol).findings.isEmpty, "partly covered is normal")
        // a full-height Claude window over the whole Firefox window
        i.windows[0] = MWindow(pid: claude.pid, owner: "Claude", name: "Claude", layer: 0, alpha: 1, x: 0, y: 25, w: 2560, h: 1415)
        var f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["hidden.901"] && f[0].action == .bringFront && f[0].safety == .auto && f[0].bundlePath == "/Applications/Firefox.app", "Firefox hidden behind Claude: brought forward")
        check(f[0].what.contains("full-height Claude"), "says full-height Claude: \(f[0].what)")
        // Clean Start's own window never counts
        i.windows[0].pid = me.pid; i.windows[0].owner = "Clean Start (Mantra)"
        check(Maint.diagnose(i, pol).findings.isEmpty, "Clean Start's window is not a cover")
        // the app in front has no window at all; Claude's is on top
        i.frontPID = chrome.pid
        i.windows = [MWindow(pid: claude.pid, owner: "Claude", layer: 0, alpha: 1, x: 0, y: 25, w: 976, h: 1415)]
        f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["front.900"] && f[0].safety == .ask && f[0].pid == claude.pid && f[0].bundlePath == "/Applications/Claude.app", "front app without a window: offers Claude: \(f.map { $0.what })")
        // the master's real case 08:20: Firefox in front, its only window on another Space (listed by OptionAll only)
        i.frontPID = firefox.pid
        i.frontElsewhere = [MWindow(pid: firefox.pid, owner: "Firefox", name: "WhatsApp", layer: 0, alpha: 1, x: 0, y: 25, w: 2560, h: 1415)]
        f = Maint.diagnose(i, pol).findings
        check(ids(f) == ["elsewhere.901"] && f[0].action == .bringHere && f[0].safety == .ask && f[0].pid == firefox.pid, "Firefox on another desktop: bring it here: \(ids(f))")
        check(f[0].what.contains("another desktop") && f[0].fix.contains("BiDi") && f[0].fix.contains("never closed"), "words: \(f[0].what) / \(f[0].fix)")
        i.frontPID = me.pid
        check(Maint.diagnose(i, pol).findings.isEmpty, "Clean Start in front is never judged")
    }

    // 10. Words, report, the JSON picture.
    do {
        check(Maint.watches(0x2000c0a) == "keys and clicks", "mask of the Assistant: \(Maint.watches(0x2000c0a))")
        check(Maint.watches(0x1c00) == "keys", "keys only")
        check(Maint.watches(0x20) == "mouse moves", "moves")
        check(Maint.classify(assistant) == .own && Maint.classify(live) == .protected && Maint.classify(chrome) == .browser
              && Maint.classify(dock) == .system && Maint.classify(kensington) == .other && Maint.classify(firefox) == .protected, "classes")
        check(Maint.classify(MProc(pid: 1, name: "Terminal", bundleID: "com.apple.Terminal")) == .protected, "Terminal is protected though Apple's")
        var i = base()
        let r = [tap(2, assistant, avg: 835, mask: 0x2000c0a)]
        i.taps = [r, r]
        let f = Maint.diagnose(i, pol)
        let text = Maint.report(f.findings, notes: f.notes, dry: true, taken: "15.12.2026")
        check(text.contains("dry run") && text.contains("Found 1, fixed 0, left 1.") && text.contains("What it does to you"), "report text:\n\(text)")
        check(Maint.report([], notes: [], dry: false, taken: "x").contains("Nothing wrong found."), "clean Mac")
        let data = try! JSONEncoder().encode(i)
        let back = try! JSONDecoder().decode(MInputs.self, from: data)
        check(back.taps == i.taps && back.procs == i.procs, "MInputs round trip")
        // the fixture used by the workflow's end-to-end step decodes
        let fx = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "tests/fixtures/case-15-12-2026.json")
        if let d = try? Data(contentsOf: fx) {
            let fi = try? JSONDecoder().decode(MInputs.self, from: d)
            check(fi != nil, "fixture decodes")
            if let fi { check(Maint.diagnose(fi, pol).findings.count == 5, "fixture: five findings, got \(Maint.diagnose(fi, pol).findings.map { $0.id })") }
        } else { check(false, "fixture missing at \(fx.path)") }
    }
}

@main
struct Tests {
    static func main() {
        runAll()
        print("MAINTENANCE tests: \(passed) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
