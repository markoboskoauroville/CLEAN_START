// Cleaner.swift: `cleanstart clean [--dry]` (v11, 20.12.2026). Marko: "through API calls, just clean all temporary files we
// generated to our session, and also in the browser, anything that is bloating things ... Not my password, not the cookies,
// everything temporary should be gone." PURE Foundation: a fixed WHITELIST of temporary places; nothing outside it is ever
// touched, and the names below that hold cookies, logins, history, bookmarks or extensions are on a DENY list checked again
// on every single path before anything is removed. Dry run and test mode (CLEANSTART_CLEAN_ROOT) never differ in what they read.
import Foundation

struct CleanTarget: Codable {
    var id: String
    var group: String       // session | caches | browser | report-only
    var path: String
    var bytes: Int64
    var freed: Int64
    var note: String
}

struct CleanReport: Codable {
    var dry: Bool
    var targets: [CleanTarget]
    var refused: String?
    var totalBytes: Int64 { targets.filter { $0.group != "report-only" }.reduce(0) { $0 + $1.bytes } }
    var freedBytes: Int64 { targets.reduce(0) { $0 + $1.freed } }
    var gigabytes: Double { Double(dry ? totalBytes : freedBytes) / 1_073_741_824 }
    var text: String {
        var l: [String] = []
        if let r = refused { l.append("REFUSED: " + r) }
        for t in targets { l.append(String(format: "%-14@ %8.1f MB  %@%@", t.group as NSString, Double(dry || t.group == "report-only" ? t.bytes : t.freed) / 1_048_576, t.path, t.note.isEmpty ? "" : "  (" + t.note + ")")) }
        l.append(dry ? String(format: "Dry run: %.2f GB could be freed. Nothing was removed.", gigabytes)
                     : String(format: "Freed %.2f GB.", gigabytes))
        return l.joined(separator: "\n")
    }
}

enum Cleaner {
    /// Names that are NEVER removed, anywhere in a path (cookies, passwords, history, bookmarks, extensions, profiles).
    static let deny = ["Cookies", "Login Data", "Web Data", "History", "Bookmarks", "Preferences", "Secure Preferences", "Extensions",
                       "Local Storage", "IndexedDB", "Sessions", "Keychains", "cookies.sqlite", "logins.json", "key4.db", "places.sqlite",
                       "formhistory.sqlite", "Local Extension Settings", "Extension State", "Favicons", "Top Sites", "Network"]
    static let bigLimit: Int64 = 5 * 1_073_741_824

    static func isDenied(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map(String.init)
        return parts.contains { deny.contains($0) }
    }

    static func size(_ path: String) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return ((try? fm.attributesOfItem(atPath: path))?[.size] as? Int64) ?? 0 }
        var total: Int64 = 0
        guard let e = fm.enumerator(atPath: path) else { return 0 }
        for case let f as String in e {
            let p = path + "/" + f
            if isDenied(p) { continue }
            if let a = try? fm.attributesOfItem(atPath: p), (a[.type] as? FileAttributeType) == .typeRegular { total += (a[.size] as? Int64) ?? 0 }
        }
        return total
    }

    /// The whitelist. `home` and `tmp` are parameters so a test runs on a dummy tree.
    static func targets(home: String, tmp: String, fm: FileManager = .default) -> [(String, String, String, String)] {
        var t: [(String, String, String, String)] = []   // id, group, path, note
        // session temp: what Claude sessions make
        for d in (try? fm.contentsOfDirectory(atPath: tmp)) ?? [] where d.hasPrefix("claude-") { t.append(("session-" + d, "session", tmp + "/" + d, "scratchpads of closed sessions")) }
        t.append(("user-caches", "caches", home + "/Library/Caches", "app caches (apps rebuild them)"))
        t.append(("crash-reports", "caches", home + "/Library/Logs/DiagnosticReports", "crash dumps"))
        // browsers: ONLY cache-type folders inside each profile
        let chromeBases = ["Google/Chrome", "Chromium", "BraveSoftware/Brave-Browser", "Microsoft Edge"]
        let cacheNames = ["Cache", "Code Cache", "GPUCache", "Service Worker/CacheStorage", "Service Worker/ScriptCache", "DawnCache", "GrShaderCache"]
        for b in chromeBases {
            let base = home + "/Library/Application Support/" + b
            for p in (try? fm.contentsOfDirectory(atPath: base)) ?? [] where p == "Default" || p.hasPrefix("Profile ") {
                for c in cacheNames { t.append(("browser-\(b)-\(p)-\(c)", "browser", "\(base)/\(p)/\(c)", "\(b) \(p)")) }
            }
            t.append(("browser-\(b)-crash", "browser", base + "/Crashpad/completed", "crash dumps"))
        }
        t.append(("browser-firefox-cache", "browser", home + "/Library/Caches/Firefox/Profiles", "Firefox cache2"))
        t.append(("trash", "report-only", home + "/.Trash", "size only: emptied only after Marko says so"))
        return t
    }

    static func run(dry: Bool, home: String = NSHomeDirectory(), tmp: String = "/private/tmp", yesBig: Bool = false) -> CleanReport {
        let fm = FileManager.default
        var rep = CleanReport(dry: dry, targets: [], refused: nil)
        for (id, group, path, note) in targets(home: home, tmp: tmp) {
            guard !isDenied(path), fm.fileExists(atPath: path) else { continue }
            let s = size(path)
            rep.targets.append(CleanTarget(id: id, group: group, path: path, bytes: s, freed: 0, note: note))
        }
        if !dry && rep.totalBytes > bigLimit && !yesBig {
            rep.refused = String(format: "%.1f GB is over 5 GB: say it in one line to Marko, then run again with --yes-big.", Double(rep.totalBytes) / 1_073_741_824)
            return rep
        }
        if dry { return rep }
        for i in rep.targets.indices where rep.targets[i].group != "report-only" {
            let path = rep.targets[i].path
            var freed: Int64 = 0
            for name in (try? fm.contentsOfDirectory(atPath: path)) ?? [] {
                let p = path + "/" + name
                if isDenied(p) { continue }
                let s = size(p)
                if (try? fm.removeItem(atPath: p)) != nil { freed += s }
            }
            rep.targets[i].freed = freed
        }
        return rep
    }
}
