// LeftoversTests.swift: leftover background items on planted plists in a temporary folder; launchctl is faked, his real
// LaunchAgents are never read or touched. Run: tests/leftovers_test.sh
import Foundation

var failures = 0, passed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failures += 1; print("FAIL line \(line): \(what)") }
}

@main struct T {
    static func main() throws {
        let fm = FileManager.default
        let t = NSTemporaryDirectory() + "leftovers-\(UUID().uuidString)"
        let agents = t + "/LaunchAgents", daemons = t + "/LaunchDaemons", backup = t + "/backup", reg = t + "/APPS.md"
        for d in [agents, daemons, t + "/work", t + "/watcher"] { try fm.createDirectory(atPath: d, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(atPath: t) }
        let script = t + "/work/ok.sh"
        try "#!/bin/sh\n".write(toFile: script, atomically: true, encoding: .utf8)
        try "* `test.registered` port 1\n".write(toFile: reg, atomically: true, encoding: .utf8)
        func plant(_ dir: String, _ label: String, _ args: [String], _ more: [String: Any] = [:]) {
            var d: [String: Any] = ["Label": label, "ProgramArguments": args]
            more.forEach { d[$0] = $1 }
            check((d as NSDictionary).write(toFile: "\(dir)/\(label).plist", atomically: true), "plant \(label)")
        }
        func files() -> [String] { ((try? fm.contentsOfDirectory(atPath: agents)) ?? []).sorted() }

        var calls: [String] = [], loaded: Set<String> = ["test.missing"]
        let l = Leftovers(userDirs: [agents], systemDirs: [daemons], home: t, backupRoot: backup, registryPath: reg,
                          makerInstalled: { $0 == "com.here" ? true : $0 == "com.unknown" ? nil : false },
                          launchctl: { a in
                              calls.append(a[0])
                              let name = (a.last! as NSString).lastPathComponent.replacingOccurrences(of: ".plist", with: "")
                              if a[0] == "print" { return loaded.contains(name) ? 0 : 113 }
                              if a[0] == "bootout" { loaded.remove(name) } else { loaded.insert(name) }
                              return 0
                          })
        l.keepPatterns = ["paceap"]

        // the order's three: script missing, app not installed, healthy
        plant(agents, "test.missing", ["/bin/bash", t + "/gone.sh"])
        plant(agents, "test.noapp", ["/bin/bash", script], ["AssociatedBundleIdentifiers": ["com.gone.App"]])
        plant(agents, "test.healthy", ["/bin/bash", script], ["AssociatedBundleIdentifiers": ["com.here.App"]])
        let before = files(), healthy = fm.contents(atPath: agents + "/test.healthy.plist")
        let found = l.find()
        check(found.map(\.label) == ["test.missing", "test.noapp"], "exactly the two leftovers, got \(found.map(\.label))")
        check(found.first?.cls == .dead && found.first?.why.contains(t + "/gone.sh") == true, "why names the missing path")
        check(found.last?.cls == .noApp && found.last?.why.contains("com.gone.App") == true, "why names the app")
        check(found.allSatisfy(\.offered), "both offered")
        for f in found { let r = l.remove(f); check(r.ok, r.words) }
        check(files() == ["test.healthy.plist"], "only the healthy one stays, got \(files())")
        check(l.removed().count == 2 && l.removed().allSatisfy { $0.backup.hasPrefix(backup + "/20") && fm.fileExists(atPath: $0.backup) }, "both in the dated backup folder")
        check(loaded.isEmpty && calls.filter { $0 == "bootout" }.count == 1, "the loaded one is taken out of launchd")
        for r in l.removed() { let u = l.undo(r); check(u.ok, u.words) }
        check(files() == before && l.removed().isEmpty, "Undo brings both back")
        check(loaded == ["test.missing"], "what was loaded is loaded again, and only that")
        check(fm.contents(atPath: agents + "/test.healthy.plist") == healthy, "the healthy one is untouched")

        // never offered, never removed
        plant(agents, "test.registered", [t + "/gone"])
        plant(agents, "com.paceap.x", [t + "/gone"])
        plant(agents, "com.apple.x", [t + "/gone"])
        plant(daemons, "test.root", [t + "/gone"])
        for name in ["test.registered", "com.paceap.x", "com.apple.x", "test.root"] {
            let i = l.find().first { $0.label == name }
            check(i != nil && i?.offered == false, "\(name) is listed, not offered")
            if let i { check(!l.remove(i).ok && fm.fileExists(atPath: i.path), "\(name) is not removed") }
        }
        check(l.find().first { $0.label == "test.root" }?.needsPassword == true, "under /Library: needs your password")
        check(!Leftovers.names("`test.registered.more`", "test.registered"), "a longer label is another item")

        // not leftovers: unplugged disk, unknown answer, a file not written yet, inline code
        plant(agents, "test.disk", ["/Volumes/NOT-CONNECTED-\(UUID().uuidString)/x"])
        plant(agents, "test.unknown", ["/bin/bash", script], ["AssociatedBundleIdentifiers": "com.unknown.App"])
        plant(agents, "test.newfile", ["/bin/bash", script, t + "/work/later.log"])
        plant(agents, "test.inline", ["/bin/bash", "-c", "/no/such/thing here"])
        // leftovers: working folder gone (table row 10), its work folder gone (row 24)
        plant(agents, "test.workdir", ["/bin/bash", script], ["WorkingDirectory": t + "/project"])
        try "".write(toFile: t + "/watcher/worker.py", atomically: true, encoding: .utf8)
        try "{\"watch\": \"\(t)/project/IN\", \"every\": 3}".write(toFile: t + "/watcher/config.json", atomically: true, encoding: .utf8)
        plant(agents, "test.watcher", ["/usr/bin/python3", t + "/watcher/worker.py"])
        let all = Dictionary(uniqueKeysWithValues: l.find().map { ($0.label, $0) })
        for name in ["test.disk", "test.unknown", "test.newfile", "test.inline"] { check(all[name] == nil, "\(name) is not a leftover: \(all[name]?.why ?? "")") }
        check(all["test.workdir"]?.cls == .dead, "working folder gone = DEAD")
        check(all["test.watcher"]?.cls == .servesNothing, "work folder gone = SERVES NOTHING")

        // items without a plist: shown only
        let e = l.find(embedded: [EmbeddedItem(label: "com.gone.vpn.ext", path: "[activated enabled]", isExtension: true),
                                  EmbeddedItem(label: "com.here.app.ext", path: "[activated enabled]", isExtension: true),
                                  EmbeddedItem(label: "com.x.y", path: t + "/.Trash/X.app/Contents/h", isExtension: false)]).filter { $0.shownOnly != nil }
        check(e.map(\.label) == ["com.gone.vpn.ext", "com.x.y"] && e.allSatisfy { !$0.offered }, "extension without app and app in the Trash: shown only")

        // found on the real Mac, 26.12.2026: Waves and macFUSE are installed under other names, items inside apps have short paths
        let known: Set<String> = ["com.wavesaudio.central", "macfuse.prefpane", "zoom.us.app"]
        check(InstalledApps.matches("com.waves", known) && InstalledApps.matches("io.macfuse", known), "another spelling of the maker is installed")
        check(!InstalledApps.matches("com.motionvfx", known), "motionVFX is not")
        check(Leftovers.inside("/Contents/Library/h.app", app: "/Applications/A.app") == "/Applications/A.app/Contents/Library/h.app", "full path inside the app")
        check(Leftovers.inside("/Library/x.plist", app: "/Applications/A.app") == "/Library/x.plist", "a full path stays")

        // a registry that is there but cannot be read: nothing is offered
        chmod(reg, 0)
        check(l.find().allSatisfy { !$0.offered }, "unreadable registry: nothing offered")
        chmod(reg, 0o644)
        // a broken record of removed items: nothing is moved
        try "broken".write(toFile: backup + "/removed.json", atomically: true, encoding: .utf8)
        if let i = l.find().first(where: { $0.label == "test.missing" }) { check(!l.remove(i).ok && fm.fileExists(atPath: i.path), "broken record: refused") }

        print("\(passed) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
