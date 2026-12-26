// Leftovers.swift (v12, 26.12.2026): background items left behind by removed programs, found, removed reversibly, undone.
// Marko: "Update my cleaner to intelligently also clean extension which are no longer in use, which are left over behind
// installations."
//
// THE ONE MODULE with the rules of what is dead (they come from the table of 26.12.2026, claude-code/briefs/
// 2026-12-26-login-items-table.md). Foundation and Security only, so tests/leftovers_test.sh compiles it alone; the window,
// the list's "program missing" note and `--leftovers --json` all ask it. Never write these rules a second time.
//
//   DEAD            the program, its script or its working folder is not on the disk
//   NO APP          the program is there, but no app of its maker is installed (or its app lies in the Trash)
//   SERVES NOTHING  it starts and runs, but every folder it is told to work on is gone
//
// Never offered: Apple's, iLok / PACE, whatever is in his registry (APPS AND SERVERS.md). A disk that is not connected and a
// path that may not be read are not "missing". Items under /Library need the password: listed, no button.
import Foundation
import Security

enum LeftClass: String, Codable { case dead = "DEAD", noApp = "NO APP", servesNothing = "SERVES NOTHING" }

struct Leftover: Codable, Identifiable {
    var id: String { path + "|" + label }
    var label: String
    var path: String             // the plist; for an item inside an app, the item itself
    var program: String
    var cls: LeftClass
    var why: String              // names the missing path or app
    var keep: String? = nil      // why it is never offered
    var needsPassword = false
    var shownOnly: String? = nil // no plist of its own to move: where it goes away instead
    /// One line: may it be removed here, and if not, why.
    var standing: String {
        if let k = keep { return "never offered: " + k }
        if let s = shownOnly { return s }
        return needsPassword ? "needs your password: shown only, not removed here" : "can be removed, and brought back with UNDO"
    }
    var offered: Bool { keep == nil && !needsPassword && shownOnly == nil }
}

struct RemovedLeftover: Codable, Identifiable {
    var id: String { backup }
    var label: String
    var original: String
    var backup: String
    var date: String
    var why: String
    var wasLoaded: Bool
    var undone = false
}

/// An item without a plist file in the three folders: inside an app, a system extension, an Open at Login app.
struct EmbeddedItem { var label: String; var path: String; var isExtension: Bool }

final class Leftovers {
    let userDirs: [String]
    let systemDirs: [String]
    let home: String
    let backupRoot: String
    let registryPath: String
    /// Is an app with this bundle id prefix ("com.maker") installed? nil = could not be found out.
    var makerInstalled: (String) -> Bool?
    /// launchctl; the tests give their own.
    var launchctl: ([String]) -> Int32
    var keepPatterns: [String] = []

    init(userDirs: [String], systemDirs: [String], home: String, backupRoot: String, registryPath: String,
         makerInstalled: @escaping (String) -> Bool?, launchctl: @escaping ([String]) -> Int32) {
        self.userDirs = userDirs; self.systemDirs = systemDirs; self.home = home
        self.backupRoot = backupRoot; self.registryPath = registryPath
        self.makerInstalled = makerInstalled; self.launchctl = launchctl
    }

    // MARK: the rules

    /// Only a clear "no such file" counts. No permission, or a disk that is not connected, is not missing.
    static func isMissing(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        var s = stat()
        if stat(path, &s) == 0 { return false }
        guard errno == ENOENT || errno == ENOTDIR else { return false }
        let c = path.split(separator: "/")
        if c.count >= 2, c[0] == "Volumes" { return stat("/Volumes/\(c[1])", &s) == 0 }
        return true
    }

    static func expand(_ p: String, home: String) -> String { p.hasPrefix("~/") ? home + p.dropFirst(1) : p }

    static func isInterpreter(_ program: String) -> Bool {
        let base = (program as NSString).lastPathComponent
        let shells: Set<String> = ["bash", "sh", "zsh", "dash", "ksh", "csh", "tcsh", "perl", "ruby", "node", "osascript", "php"]
        return shells.contains(base) || base.hasPrefix("python")
    }

    /// The script an interpreter is told to run (nil for inline code or a module).
    static func script(_ program: String, _ args: [String], home: String) -> String? {
        guard isInterpreter(program) else { return nil }
        let rest = Array(args.dropFirst())
        if rest.contains("-c") || rest.contains("-e") || rest.contains("-m") { return nil }
        guard let s = rest.first(where: { !$0.hasPrefix("-") }) else { return nil }
        let p = expand(s, home: home)
        return p.hasPrefix("/") ? p : nil
    }

    /// The program of a launchd job, or its script, when it is not on disk.
    static func missingProgram(_ program: String, _ args: [String], home: String) -> String? {
        if isMissing(program) { return program }
        if let s = script(program, args, home: home), isMissing(s) { return s }
        return nil
    }

    static func inTrash(_ p: String) -> Bool { p.contains("/.Trash/") || p.contains("/.Trashes/") }

    /// The database keeps an item inside an app as "Contents/...", read back as "/Contents/...": the full path (v12; until
    /// v11 the list showed the short one).
    static func inside(_ path: String, app: String?) -> String {
        guard let app, !path.hasPrefix("/") || path.hasPrefix("/Contents/") else { return path }
        return (app as NSString).appendingPathComponent(path)
    }

    /// "com.maker.App.Helper" -> "com.maker"
    static func maker(_ id: String) -> String? {
        let c = id.split(separator: ".")
        return c.count >= 3 ? "\(c[0]).\(c[1])" : nil
    }

    /// The bundle ids a job says it belongs to: AssociatedBundleIdentifiers, or the apps a root helper answers to.
    static func owners(_ plist: [String: Any], program: String) -> [String] {
        if let a = plist["AssociatedBundleIdentifiers"] as? [String] { return a }
        if let a = plist["AssociatedBundleIdentifiers"] as? String { return [a] }
        guard !isInterpreter(program), !program.isEmpty,
              let info = CFBundleCopyInfoDictionaryForURL(URL(fileURLWithPath: program) as CFURL) as? [String: Any],
              let clients = info["SMAuthorizedClients"] as? [String] else { return [] }
        return clients.compactMap { c in
            guard let r = c.range(of: #"identifier "?[A-Za-z0-9.\-]+"#, options: .regularExpression) else { return nil }
            return c[r].dropFirst("identifier ".count).replacingOccurrences(of: "\"", with: "")
        }
    }

    /// Folders the job is told to work on: watched paths, its arguments, and the config.json beside its script.
    static func workFolders(_ plist: [String: Any], script: String?, args: [String], home: String) -> [String] {
        var all = (plist["WatchPaths"] as? [String] ?? []) + (plist["QueueDirectories"] as? [String] ?? [])
        if script != nil || !isInterpreter(args.first ?? "") { all += args.dropFirst() }   // inline code is not a list of folders
        if let s = script {
            let config = (s as NSString).deletingLastPathComponent + "/config.json"
            if let d = FileManager.default.contents(atPath: config), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                all += j.values.compactMap { $0 as? String }
            }
        }
        return all.map { expand($0, home: home) }.filter { $0.hasPrefix("/") && $0 != script }
    }

    /// A file not written yet is no sign; the folder around it gone too is.
    static func folderGone(_ p: String) -> Bool { isMissing(p) && isMissing((p as NSString).deletingLastPathComponent) }

    func noAppReason(_ ids: [String]) -> String? {
        let makers = Set(ids.compactMap(Leftovers.maker))
        guard !makers.isEmpty else { return nil }
        for m in makers where makerInstalled(m) != false { return nil }   // installed, or not known: not a leftover
        return "its app is not installed: \(ids[0]) (no app of \(makers.sorted().joined(separator: ", ")) on this Mac)"
    }

    func judge(_ plist: [String: Any]) -> (LeftClass, String)? {
        let args = plist["ProgramArguments"] as? [String] ?? []
        let program = Leftovers.expand(plist["Program"] as? String ?? args.first ?? "", home: home)
        if let gone = Leftovers.missingProgram(program, args, home: home) { return (.dead, "missing: \(gone)") }
        if let w = (plist["WorkingDirectory"] as? String).map({ Leftovers.expand($0, home: home) }), Leftovers.isMissing(w) {
            return (.dead, "its working folder is missing: \(w)")
        }
        let script = Leftovers.script(program, args, home: home)
        for p in [program, script ?? ""] where Leftovers.inTrash(p) { return (.noApp, "its program lies in the Trash: \(p)") }
        if let why = noAppReason(Leftovers.owners(plist, program: program)) { return (.noApp, why) }
        let folders = Leftovers.workFolders(plist, script: script, args: args, home: home)
        if let first = folders.first(where: Leftovers.folderGone), folders.allSatisfy(Leftovers.isMissing) {
            return (.servesNothing, "it runs, but the folder it works on is gone: \(first)")
        }
        return nil
    }

    // MARK: what is never offered

    static func signedByApple(_ path: String) -> Bool {
        var code: SecStaticCode?, req: SecRequirement?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &req) == errSecSuccess, let req else { return false }
        return SecStaticCodeCheckValidity(code, [], req) == errSecSuccess
    }

    /// The registry's lines. nil = the file is there but may not be read: then nothing is offered.
    func registry() -> [String]? {
        if Leftovers.isMissing(registryPath) { return [] }
        guard let t = try? String(contentsOfFile: registryPath, encoding: .utf8) else { return nil }
        return t.components(separatedBy: "\n")
    }

    static func names(_ line: String, _ word: String) -> Bool {   // the whole word, not a part of a longer label
        guard !word.isEmpty, line.contains(word) else { return false }
        let p = "(?<![A-Za-z0-9_-])" + NSRegularExpression.escapedPattern(for: word) + "(?![A-Za-z0-9_-]|\\.[A-Za-z0-9])"
        return line.range(of: p, options: .regularExpression) != nil
    }

    func keepReason(label: String, path: String, program: String, script: String?, registry: [String]?) -> String? {
        if label.hasPrefix("com.apple.") || path.hasPrefix("/System/") { return "Apple's own item" }
        let hay = "\(label)\n\(path)\n\(program)".lowercased()
        if keepPatterns.contains(where: { hay.contains($0) }) { return "iLok / PACE: your audio plug-ins need it" }
        if !program.isEmpty, !Leftovers.isInterpreter(program), !Leftovers.isMissing(program), Leftovers.signedByApple(program) {
            return "its program is signed by Apple"
        }
        guard let registry else { return "your registry could not be read (\(registryPath)), so nothing is offered" }
        // an interpreter is named all over the registry and says nothing about this item
        let words = [label, script ?? "", Leftovers.isInterpreter(program) ? "" : program].filter { !$0.isEmpty }
        for (n, line) in registry.enumerated() where words.contains(where: { Leftovers.names(line, $0) || Leftovers.names(line, short($0)) }) {
            return "in your registry, APPS AND SERVERS.md line \(n + 1)"
        }
        return nil
    }
    private func short(_ p: String) -> String { p.hasPrefix(home + "/") ? "~" + p.dropFirst(home.count) : p }

    // MARK: finding

    func find(embedded: [EmbeddedItem] = []) -> [Leftover] {
        let reg = registry()
        var out: [Leftover] = []
        for (dirs, system) in [(userDirs, false), (systemDirs, true)] {
            for dir in dirs {
                let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".plist") }.sorted()
                for f in files { if let l = check("\(dir)/\(f)", system: system, registry: reg) { out.append(l) } }
            }
        }
        for e in embedded {
            var l: Leftover
            if Leftovers.inTrash(e.path) {
                l = Leftover(label: e.label, path: e.path, program: e.path, cls: .noApp, why: "its app lies in the Trash: \(e.path)")
                l.shownOnly = "goes away when you empty the Trash and restart"
            } else if e.isExtension {
                guard let why = noAppReason([e.label]) else { continue }
                l = Leftover(label: e.label, path: e.path, program: "", cls: .noApp, why: why)
                l.shownOnly = "only System Settings › Login Items & Extensions can remove it"
            } else if Leftovers.isMissing(e.path) {
                l = Leftover(label: e.label, path: e.path, program: e.path, cls: .dead, why: "missing: \(e.path)")
                l.shownOnly = "switch it off in System Settings › Login Items & Extensions"
            } else { continue }
            l.keep = keepReason(label: e.label, path: e.path, program: "", script: nil, registry: reg)
            out.append(l)
        }
        return out
    }

    private func check(_ path: String, system: Bool, registry reg: [String]?) -> Leftover? {
        guard let p = NSDictionary(contentsOfFile: path) as? [String: Any], !p.isEmpty, let (cls, why) = judge(p) else { return nil }
        let args = p["ProgramArguments"] as? [String] ?? []
        let program = Leftovers.expand(p["Program"] as? String ?? args.first ?? "", home: home)
        let label = p["Label"] as? String ?? String((path as NSString).lastPathComponent.dropLast(6))
        var l = Leftover(label: label, path: path, program: program, cls: cls, why: why)
        l.needsPassword = system
        l.keep = keepReason(label: label, path: path, program: program,
                            script: Leftovers.script(program, args, home: home), registry: reg)
        return l
    }

    // MARK: removing and bringing back

    private var recordURL: URL { URL(fileURLWithPath: backupRoot).appendingPathComponent("removed.json") }

    /// A record that cannot be read stops everything: it is the way back.
    private func records() throws -> [RemovedLeftover] {
        guard FileManager.default.fileExists(atPath: recordURL.path) else { return [] }
        return try JSONDecoder().decode([RemovedLeftover].self, from: Data(contentsOf: recordURL))
    }
    private func save(_ r: [RemovedLeftover]) throws {
        try FileManager.default.createDirectory(atPath: backupRoot, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(r).write(to: recordURL, options: .atomic)
    }
    func removed() -> [RemovedLeftover] { ((try? records()) ?? []).filter { !$0.undone && FileManager.default.fileExists(atPath: $0.backup) } }

    /// The plist is moved (never deleted), then the job is taken out of launchd. Judged again first: the list may be old.
    func remove(_ item: Leftover) -> (ok: Bool, words: String) {
        let dir = (item.path as NSString).deletingLastPathComponent
        guard userDirs.contains(dir), let now = check(item.path, system: false, registry: registry()), now.offered, now.label == item.label else {
            return (false, "\(item.label) was not removed: it is not a leftover that may be removed.")
        }
        let fm = FileManager.default
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss"
        let stamp = f.string(from: Date())
        var folder = "\(backupRoot)/\(stamp)", n = 2
        while fm.fileExists(atPath: folder) { folder = "\(backupRoot)/\(stamp)-\(n)"; n += 1 }
        let target = "gui/\(getuid())/\(now.label)"
        let to = "\(folder)/\((item.path as NSString).lastPathComponent)"
        do {
            var all = try records()
            let loaded = launchctl(["print", target]) == 0
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
            all.append(RemovedLeftover(label: now.label, original: item.path, backup: to, date: stamp, why: now.why, wasLoaded: loaded))
            try save(all)                                   // the way back is written before anything moves
            try fm.moveItem(atPath: item.path, toPath: to)
            if loaded, launchctl(["bootout", target]) != 0, launchctl(["print", target]) == 0 {
                return (true, "\(now.label): its file was moved to \(folder), but it did not stop; it is gone after a restart.")
            }
            return (true, "\(now.label) removed. Its file is kept in \(folder).")
        } catch { return (false, "\(now.label) was not removed: \(error.localizedDescription)") }
    }

    func undo(_ r: RemovedLeftover) -> (ok: Bool, words: String) {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: r.original) else { return (false, "\(r.label) was not brought back: \(r.original) is there already.") }
        do {
            var all = try records()
            guard let i = all.firstIndex(where: { $0.backup == r.backup && !$0.undone }) else { return (false, "\(r.label) was not brought back: no record of it.") }
            try fm.moveItem(atPath: r.backup, toPath: r.original)
            all[i].undone = true
            try save(all)
            if r.wasLoaded, launchctl(["bootstrap", "gui/\(getuid())", r.original]) != 0 {
                return (true, "\(r.label) is back in its place; it starts at the next login.")
            }
            return (true, "\(r.label) is back in its place.")
        } catch { return (false, "\(r.label) was not brought back: \(error.localizedDescription)") }
    }
}

/// The apps on this Mac by bundle id: the Applications folders first, then Spotlight. One per scan (it remembers).
final class InstalledApps {
    private let home: String
    private var known: [String: Bool?] = [:]
    /// Bundle ids and names, lower case. File systems and preference panes count too (macFUSE has no app).
    private lazy var ids: Set<String> = {
        var r = Set<String>()
        for dir in ["/Library/Filesystems", "/Library/PreferencePanes"] {
            for n in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
                if let id = NSDictionary(contentsOfFile: "\(dir)/\(n)/Contents/Info.plist")?["CFBundleIdentifier"] as? String { r.insert(id.lowercased()) }
                r.insert(n.lowercased())
            }
        }
        func walk(_ dir: String, _ depth: Int) {
            for n in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where !n.hasPrefix(".") {
                let p = "\(dir)/\(n)"
                if n.hasSuffix(".app") {
                    r.insert(n.lowercased())
                    if let id = NSDictionary(contentsOfFile: p + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String { r.insert(id.lowercased()) }
                } else if depth > 0 { walk(p, depth - 1) }
            }
        }
        walk("/Applications", 2); walk(home + "/Applications", 2)
        return r
    }()
    init(home: String) { self.home = home }

    /// One maker, several spellings: Waves' helper says com.waves, its app com.WavesAudio.central. A doubt counts as installed.
    static func matches(_ prefix: String, _ known: Set<String>) -> Bool {
        let low = prefix.lowercased(), word = low.split(separator: ".").last.map(String.init) ?? low
        return known.contains { k in
            k.hasPrefix(low + ".") || (word.count >= 4 && k.split(whereSeparator: { ". -_".contains($0) }).contains { $0.hasPrefix(word) })
        }
    }

    func maker(_ prefix: String) -> Bool? {
        if let k = known[prefix] { return k }
        var answer: Bool? = InstalledApps.matches(prefix, ids) ? true : nil
        if answer == nil {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
            p.arguments = ["kMDItemContentType == 'com.apple.application-bundle' && kMDItemCFBundleIdentifier == '\(prefix).*'c"]
            p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil {
                let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    answer = out.split(separator: "\n").contains { !Leftovers.inTrash(String($0)) && !Leftovers.isMissing(String($0)) }
                }
            }
        }
        known[prefix] = .some(answer)
        return answer
    }
}
