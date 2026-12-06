import Foundation

/// Recognises the game executable the user picks: a 64-bit Windows PE or a 32-bit Intel Mach-O.
enum BinaryKind: Equatable {
    case win64
    case win32                       // 32-bit Windows: framework target "win32" (experimental, not handled here)
    case mac32(textLo: UInt32, textHi: UInt32, fat: Bool)
    case macOther(String)            // a Mac binary without an i386 slice
    case unknown(String)

    var label: String {
        switch self {
        case .win64: return "Windows x86-64 (PE32+)"
        case .win32: return "Windows 32-bit (PE32)"
        case .mac32(_, _, let fat): return fat ? "Mac Intel 32-bit (binario universale, verrà estratta la parte i386)" : "Mac Intel 32-bit (i386 Mach-O)"
        case .macOther(let s): return "Mac \(s)"
        case .unknown(let s): return s
        }
    }
    var supported: Bool {
        switch self { case .win64, .mac32: return true; default: return false }
    }
}

enum BinaryInspector {
    static func inspect(_ url: URL) -> BinaryKind {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return .unknown("File non leggibile") }
        defer { try? fh.close() }
        guard let head = try? fh.read(upToCount: 4096), head.count >= 64 else { return .unknown("File troppo piccolo") }

        // Windows PE
        if head[0] == 0x4D && head[1] == 0x5A {
            let peOff = Int(le32(head, 0x3C))
            var pe = head
            if peOff + 6 > head.count {
                try? fh.seek(toOffset: UInt64(peOff))
                pe = (try? fh.read(upToCount: 8)) ?? Data()
                return peMachine(pe, 0)
            }
            return peMachine(pe, peOff)
        }

        let magicBE = be32(head, 0)
        let magicLE = le32(head, 0)
        // fat / universal
        if magicBE == 0xCAFEBABE {
            let n = Int(be32(head, 4))
            var archs: [String] = []
            for i in 0..<min(n, 16) {
                let o = 8 + i * 20
                guard o + 20 <= head.count else { break }
                let cpu = be32(head, o)
                let off = be32(head, o + 8)
                archs.append(cpuName(cpu))
                if cpu == 7 {
                    if let r = textRange(fh, sliceOffset: UInt64(off)) { return .mac32(textLo: r.0, textHi: r.1, fat: true) }
                }
            }
            return .macOther("universale senza i386 (\(archs.joined(separator: ", ")))")
        }
        if magicLE == 0xFEEDFACE {
            if le32(head, 4) == 7, let r = textRange(fh, sliceOffset: 0) { return .mac32(textLo: r.0, textHi: r.1, fat: false) }
            return .macOther("32-bit non Intel")
        }
        if magicLE == 0xFEEDFACF { return .macOther("64-bit (\(cpuName(le32(head, 4)))): gira già sui Mac moderni") }
        return .unknown("Formato non riconosciuto: scegli un .exe Windows o l'eseguibile di un gioco Mac")
    }

    private static func peMachine(_ d: Data, _ o: Int) -> BinaryKind {
        guard d.count >= o + 6, d[o] == 0x50, d[o + 1] == 0x45, d[o + 2] == 0, d[o + 3] == 0 else {
            return .unknown("Eseguibile DOS/sconosciuto")
        }
        let machine = UInt16(d[o + 4]) | UInt16(d[o + 5]) << 8
        switch machine {
        case 0x8664: return .win64
        case 0x014C: return .win32
        case 0xAA64: return .unknown("Windows ARM64: non supportato")
        default: return .unknown(String(format: "Windows, architettura 0x%04x non supportata", machine))
        }
    }

    /// The __TEXT,__text section of an i386 Mach-O at `sliceOffset`.
    private static func textRange(_ fh: FileHandle, sliceOffset: UInt64) -> (UInt32, UInt32)? {
        try? fh.seek(toOffset: sliceOffset)
        guard let hdr = try? fh.read(upToCount: 28), hdr.count == 28, le32(hdr, 0) == 0xFEEDFACE else { return nil }
        let ncmds = Int(le32(hdr, 16)), size = Int(le32(hdr, 20))
        guard let cmds = try? fh.read(upToCount: size), cmds.count == size else { return nil }
        var o = 0
        for _ in 0..<ncmds {
            guard o + 8 <= cmds.count else { break }
            let cmd = le32(cmds, o), cmdsize = Int(le32(cmds, o + 4))
            if cmd == 1 /* LC_SEGMENT */, o + 56 <= cmds.count {
                let nsects = Int(le32(cmds, o + 48))
                for s in 0..<nsects {
                    let so = o + 56 + s * 68
                    guard so + 68 <= cmds.count else { break }
                    if cstr(cmds, so, 16) == "__text" && cstr(cmds, so + 16, 16) == "__TEXT" {
                        let addr = le32(cmds, so + 32), sz = le32(cmds, so + 36)
                        return (addr, addr &+ sz)
                    }
                }
            }
            if cmdsize <= 0 { break }
            o += cmdsize
        }
        return nil
    }

    private static func cpuName(_ c: UInt32) -> String {
        switch c { case 7: return "i386"; case 0x01000007: return "x86_64"; case 18: return "ppc"; case 0x0100000C: return "arm64"; default: return "cpu \(c)" }
    }
    private static func le32(_ d: Data, _ o: Int) -> UInt32 {
        let b = d.startIndex + o
        return UInt32(d[b]) | UInt32(d[b + 1]) << 8 | UInt32(d[b + 2]) << 16 | UInt32(d[b + 3]) << 24
    }
    private static func be32(_ d: Data, _ o: Int) -> UInt32 {
        let b = d.startIndex + o
        return UInt32(d[b]) << 24 | UInt32(d[b + 1]) << 16 | UInt32(d[b + 2]) << 8 | UInt32(d[b + 3])
    }
    private static func cstr(_ d: Data, _ o: Int, _ n: Int) -> String {
        let b = d.startIndex + o
        let bytes = d[b..<(b + n)].prefix { $0 != 0 }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Facts found around the picked file: Steam folder and app ID, a Mac app's bundle details.
struct GameDiscovery {
    var steamFolder: String?
    var steamAppID: UInt32?
    var gameFolder: URL?
    // Mac
    var appBundle: URL?
    var bundleID: String?
    var bundleName: String?
    var iconPath: String?

    static func discover(_ exe: URL) -> GameDiscovery {
        var g = GameDiscovery()
        g.gameFolder = exe.deletingLastPathComponent()
        let comps = exe.pathComponents
        if let i = comps.firstIndex(where: { $0.lowercased() == "common" }), i > 0, comps[i - 1].lowercased() == "steamapps", i + 1 < comps.count {
            let folder = comps[i + 1]
            g.steamFolder = folder
            let steamapps = URL(fileURLWithPath: NSString.path(withComponents: Array(comps[0..<i])))
            g.steamAppID = appID(steamapps: steamapps, installdir: folder)
            g.gameFolder = steamapps.appendingPathComponent("common").appendingPathComponent(folder)
        }
        // Mac app: …/Foo.app/Contents/MacOS/Foo
        if comps.count >= 4, comps[comps.count - 2] == "MacOS", comps[comps.count - 3] == "Contents", comps[comps.count - 4].hasSuffix(".app") {
            let app = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            g.appBundle = app
            if let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) {
                g.bundleID = info["CFBundleIdentifier"] as? String
                g.bundleName = (info["CFBundleName"] as? String) ?? (info["CFBundleDisplayName"] as? String)
                if var icon = info["CFBundleIconFile"] as? String {
                    if !icon.hasSuffix(".icns") { icon += ".icns" }
                    let p = app.appendingPathComponent("Contents/Resources").appendingPathComponent(icon).path
                    if Paths.exists(p) { g.iconPath = p }
                }
            }
        }
        return g
    }

    /// The executable of a picked .app bundle.
    static func executable(ofApp app: URL) -> URL? {
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let name = (info?["CFBundleExecutable"] as? String) ?? app.deletingPathExtension().lastPathComponent
        let u = app.appendingPathComponent("Contents/MacOS").appendingPathComponent(name)
        return Paths.exists(u.path) ? u : nil
    }

    private static func appID(steamapps: URL, installdir: String) -> UInt32? {
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: steamapps.path) else { return nil }
        for f in files where f.hasPrefix("appmanifest_") && f.hasSuffix(".acf") {
            guard let s = try? String(contentsOf: steamapps.appendingPathComponent(f), encoding: .utf8) else { continue }
            if s.range(of: "\"installdir\"\\s+\"\(NSRegularExpression.escapedPattern(for: installdir))\"", options: [.regularExpression, .caseInsensitive]) != nil {
                return UInt32(f.dropFirst("appmanifest_".count).dropLast(".acf".count))
            }
        }
        return nil
    }
}
