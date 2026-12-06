import Foundation

/// One thing the framework needs on this Mac, how to check it and how to fix it.
struct Requirement: Identifiable {
    enum Fix {
        case inApp(String)          // run in the app's console
        case terminal(String)       // needs a password or interaction: open Terminal
        case url(String)            // download page
        case none
    }
    enum Level { case required, recommended, optional }

    let id: String
    let title: String
    let detail: String
    let level: Level
    let check: () -> (ok: Bool, info: String)
    let fix: Fix
    var fixLabel = "Installa"
}

enum Requirements {
    static var brew: String { Paths.exists("/opt/homebrew/bin/brew") ? "/opt/homebrew/bin/brew" : "brew" }

    static func all() -> [Requirement] {
        let fw = Paths.framework, venv = Paths.venv
        return [
            Requirement(id: "arm64", title: "Mac con Apple Silicon",
                        detail: "Le app generate sono arm64 native.", level: .required,
                        check: {
                            let r = Runner.capture("sysctl -n hw.optional.arm64")
                            return (r.output == "1", Runner.capture("sysctl -n machdep.cpu.brand_string").output)
                        }, fix: .none),
            Requirement(id: "macos", title: "macOS 26 o successivo",
                        detail: "Il runtime Windows richiede macOS 26 (i giochi Mac 32-bit funzionano da macOS 11).", level: .recommended,
                        check: {
                            let v = ProcessInfo.processInfo.operatingSystemVersion
                            return (v.majorVersion >= 26, "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
                        }, fix: .inApp("open 'x-apple.systempreferences:com.apple.Software-Update-Settings.extension'"),
                        fixLabel: "Aggiorna"),
            Requirement(id: "clt", title: "Xcode Command Line Tools",
                        detail: "clang, make, git, codesign.", level: .required,
                        check: {
                            let r = Runner.capture("xcode-select -p && clang --version | head -1")
                            return (r.status == 0, r.output.split(separator: "\n").last.map(String.init) ?? "")
                        }, fix: .inApp("xcode-select --install; echo 'Segui la finestra di installazione di Apple, poi premi Ricontrolla.'")),
            Requirement(id: "brew", title: "Homebrew",
                        detail: "Gestore pacchetti usato per Python e per gli strumenti del driver Vulkan.", level: .required,
                        check: {
                            let ok = Paths.exists("/opt/homebrew/bin/brew")
                            return (ok, ok ? Runner.capture("/opt/homebrew/bin/brew --version | head -1").output : "non trovato in /opt/homebrew")
                        }, fix: .terminal("/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\"")),
            Requirement(id: "python", title: "Python 3.13 (Homebrew)",
                        detail: "lief 0.16.6 ha pacchetti fino a Python 3.13.", level: .required,
                        check: {
                            let r = Runner.capture("/opt/homebrew/bin/python3.13 --version")
                            return (r.status == 0, r.status == 0 ? r.output : "non installato")
                        }, fix: .inApp("\(brew) install python@3.13")),
            Requirement(id: "framework", title: "Recomp-Framework",
                        detail: "Scaricato in \(fw.path)", level: .required,
                        check: {
                            guard Paths.frameworkReady else { return (false, "non scaricato") }
                            return (true, Runner.capture("git -C \(sh(fw)) log -1 --format='%h · %cr'").output)
                        }, fix: .inApp("mkdir -p \(sh(Paths.workspace)) && git clone https://github.com/NightSightProductions/Recomp-Framework.git \(sh(fw))"),
                        fixLabel: "Scarica"),
            Requirement(id: "venv", title: "Ambiente Python (capstone, lief)",
                        detail: "Un ambiente dedicato in \(venv.path) con le versioni richieste.", level: .required,
                        check: {
                            let r = Runner.capture("\(sh(Paths.venvPython)) -c 'import capstone, lief; print(\"capstone\", capstone.__version__, \"· lief\", lief.__version__)'")
                            return (r.status == 0, r.status == 0 ? r.output : "da creare")
                        }, fix: .inApp("rm -rf \(sh(venv)) && /opt/homebrew/bin/python3.13 -m venv \(sh(venv)) && \(sh(venv))/bin/pip install --upgrade pip && \(sh(venv))/bin/pip install capstone==5.0.6 lief==0.16.6"),
                        fixLabel: "Crea"),
            Requirement(id: "rosetta", title: "Rosetta 2",
                        detail: "Serve solo per il test delle istruzioni (make fuzz).", level: .optional,
                        check: {
                            let r = Runner.capture("arch -x86_64 /usr/bin/true")
                            return (r.status == 0, r.status == 0 ? "installata" : "non installata")
                        }, fix: .terminal("softwareupdate --install-rosetta --agree-to-license")),
            Requirement(id: "kktools", title: "Strumenti per il driver Vulkan",
                        detail: "llvm, libclc, spirv-llvm-translator, meson, ninja: per compilare KosmicKrisp (giochi Vulkan).", level: .recommended,
                        check: {
                            let need = ["llvm", "libclc", "spirv-llvm-translator", "meson", "ninja"]
                            let r = Runner.capture("\(brew) list --formula -1 2>/dev/null")
                            let have = Set(r.output.split(separator: "\n").map(String.init))
                            let missing = need.filter { !have.contains($0) }
                            return (missing.isEmpty, missing.isEmpty ? "tutti installati" : "mancano: " + missing.joined(separator: ", "))
                        }, fix: .inApp("\(brew) install llvm libclc spirv-llvm-translator meson ninja")),
            Requirement(id: "vulkansdk", title: "Vulkan SDK (LunarG)",
                        detail: "Serve il loader in /usr/local/lib: durante l'installazione scegli \"System Global Installation\".", level: .recommended,
                        check: {
                            let ok = Paths.exists("/usr/local/lib/libvulkan.1.dylib")
                            return (ok, ok ? "/usr/local/lib/libvulkan.1.dylib" : "non trovato")
                        }, fix: .url("https://vulkan.lunarg.com/sdk/home#mac"), fixLabel: "Scarica"),
            Requirement(id: "claude", title: "Claude Code",
                        detail: "Per correggere i bug in automatico (scheda Claude Code di ogni progetto).", level: .recommended,
                        check: {
                            let r = Runner.capture("ls ~/.local/bin/claude /opt/homebrew/bin/claude /usr/local/bin/claude 2>/dev/null | head -1; zsh -lc 'command -v claude' 2>/dev/null")
                            let path = r.output.split(separator: "\n").first.map(String.init) ?? ""
                            return (!path.isEmpty, path.isEmpty ? "non installato" : path)
                        }, fix: .terminal("curl -fsSL https://claude.ai/install.sh | bash")),
            Requirement(id: "openssl", title: "OpenSSL 3",
                        detail: "Facoltativo: certificati e DTLS per i giochi online.", level: .optional,
                        check: {
                            let ok = Paths.exists("/opt/homebrew/opt/openssl@3/lib/libcrypto.a")
                            return (ok, ok ? "installato" : "non installato")
                        }, fix: .inApp("\(brew) install openssl@3")),
        ]
    }
}
