import Foundation

/// One thing the framework needs on this Mac: how to check it and how the app installs it (no Terminal):
/// the scripts are scripts/install/*.sh in the repository, the same ones CI runs.
struct Requirement: Identifiable {
    enum Need { case always, vulkan, optional }
    let id: String
    let title: String
    let detail: String
    let need: Need
    let check: @Sendable () -> (ok: Bool, info: String)
    /// Shell commands run by the app; nil when it can only be checked.
    let install: String?
}

enum Requirements {
    static let brew = "/opt/homebrew/bin/brew"

    static func all() -> [Requirement] {
        let fw = Paths.framework
        // With the Python included in the app, Homebrew is only needed for the Vulkan driver and the optional tools.
        let included = Engine.bundledPython != nil
        let wsPython = Paths.workspace.appendingPathComponent("python/bin/python3").path
        return [
            Requirement(id: "arm64", title: "Mac con Apple Silicon", detail: "Le app generate sono arm64 native.", need: .always,
                        check: { (Runner.capture("sysctl -n hw.optional.arm64").output == "1", Runner.capture("sysctl -n machdep.cpu.brand_string").output) },
                        install: nil),
            Requirement(id: "clt", title: "Strumenti per sviluppatori di Apple", detail: "Compilatore, make e git.", need: .always,
                        check: { let r = Runner.capture("xcode-select -p"); return (r.status == 0, r.status == 0 ? "installati" : "mancano") },
                        install: Engine.installCommand("clt")),
            Requirement(id: "brew", title: "Homebrew",
                        detail: included ? "Installa gli strumenti del driver Vulkan e quelli facoltativi." : "Installa Python e gli strumenti del driver Vulkan.",
                        need: included ? .vulkan : .always,
                        check: { (Paths.exists(brew), Paths.exists(brew) ? "installato" : "manca") },
                        install: Engine.installCommand("brew")),
            Requirement(id: "python", title: "Python 3.13",
                        detail: included ? "Per il traduttore del framework: incluso nell'app." : "Per il traduttore del framework.", need: .always,
                        check: {
                            for py in [wsPython, "/opt/homebrew/bin/python3.13"] where Paths.exists(py) {
                                let r = Runner.capture("\(sh(py)) --version")
                                if r.status == 0 { return (true, r.output) }
                            }
                            return (false, included ? "da copiare dall'app" : "manca")
                        },
                        install: Engine.installCommand("python")),
            Requirement(id: "framework", title: "Recomp-Framework",
                        detail: "Il traduttore e il runtime, in \(fw.path)" + (Engine.resources.map { Paths.exists($0.appendingPathComponent("Recomp-Framework.bundle").path) } == true ? ": l'originale, senza modifiche (incluso nell'app, aggiornato quando c'è rete)." : "."),
                        need: .always,
                        check: {
                            guard Paths.frameworkReady else { return (false, "da scaricare") }
                            let r = Runner.capture("git -C \(sh(fw)) log -1 --format='%h · %cr'")
                            return (true, r.status == 0 ? "aggiornato a " + r.output : "pronto")
                        },
                        install: Engine.installCommand("framework")),
            Requirement(id: "venv", title: "Ambiente Python", detail: "capstone 5.0.6 e lief 0.16.6.", need: .always,
                        check: {
                            let r = Runner.capture("\(sh(Paths.venvPython)) -c 'import capstone, lief; print(\"capstone\", capstone.__version__, \"· lief\", lief.__version__)'")
                            return (r.status == 0, r.status == 0 ? r.output : "da creare")
                        },
                        install: Engine.installCommand("venv")),
            Requirement(id: "kktools", title: "Strumenti del driver Vulkan", detail: "llvm, libclc, spirv-llvm-translator, meson, ninja.", need: .vulkan,
                        check: {
                            let have = Set(Runner.capture("\(brew) list --formula -1 2>/dev/null").output.split(separator: "\n").map(String.init))
                            let missing = ["llvm", "libclc", "spirv-llvm-translator", "meson", "ninja"].filter { !have.contains($0) }
                            return (missing.isEmpty, missing.isEmpty ? "installati" : "mancano " + missing.joined(separator: ", "))
                        },
                        install: Engine.installCommand("kktools")),
            Requirement(id: "vulkansdk", title: "Vulkan SDK", detail: "Il loader Vulkan in /usr/local/lib.", need: .vulkan,
                        check: { let ok = Paths.exists("/usr/local/lib/libvulkan.1.dylib"); return (ok, ok ? "installato" : "manca") },
                        install: Engine.installCommand("vulkansdk")),
            Requirement(id: "rosetta", title: "Rosetta 2", detail: "Solo per la verifica facoltativa delle istruzioni.", need: .optional,
                        check: { let r = Runner.capture("arch -x86_64 /usr/bin/true"); return (r.status == 0, r.status == 0 ? "installata" : "non installata") },
                        install: Engine.installCommand("rosetta")),
            Requirement(id: "extractors", title: "7-Zip e innoextract", detail: "Facoltativi: aprono i giochi distribuiti come installer (setup.exe).", need: .optional,
                        check: {
                            let ok = Paths.exists("/opt/homebrew/bin/7zz") && Paths.exists("/opt/homebrew/bin/innoextract")
                            return (ok, ok ? "installati" : "non installati")
                        },
                        install: Engine.installCommand("extractors")),
            Requirement(id: "openssl", title: "OpenSSL 3", detail: "Facoltativo: certificati per i giochi online.", need: .optional,
                        check: { let ok = Paths.exists("/opt/homebrew/opt/openssl@3/lib/libcrypto.a"); return (ok, ok ? "installato" : "non installato") },
                        install: Engine.installCommand("openssl")),
        ]
    }
}
