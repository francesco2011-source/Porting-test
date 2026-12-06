import Foundation

/// One thing the framework needs on this Mac: how to check it and how the app installs it (no Terminal).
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

    /// Shell snippet that runs `script` as administrator: macOS shows its own password window.
    static func asRoot(_ script: String) -> String {
        """
        RS_ADMIN=$(mktemp -t recompstudio)
        cat > "$RS_ADMIN" <<'RS_ADMIN_EOF'
        \(script)
        RS_ADMIN_EOF
        /usr/bin/osascript -e "do shell script \\"/bin/zsh $RS_ADMIN\\" with administrator privileges"
        RS_STATUS=$?; rm -f "$RS_ADMIN"; [ $RS_STATUS -eq 0 ]
        """
    }

    static func all() -> [Requirement] {
        let fw = Paths.framework, venv = Paths.venv
        return [
            Requirement(id: "arm64", title: "Mac con Apple Silicon", detail: "Le app generate sono arm64 native.", need: .always,
                        check: { (Runner.capture("sysctl -n hw.optional.arm64").output == "1", Runner.capture("sysctl -n machdep.cpu.brand_string").output) },
                        install: nil),
            Requirement(id: "clt", title: "Strumenti per sviluppatori di Apple", detail: "Compilatore, make e git.", need: .always,
                        check: { let r = Runner.capture("xcode-select -p"); return (r.status == 0, r.status == 0 ? "installati" : "mancano") },
                        install: """
                        echo "Si apre la finestra di Apple: premi «Installa» e attendi."
                        xcode-select --install >/dev/null 2>&1
                        for i in $(seq 1 720); do xcode-select -p >/dev/null 2>&1 && exit 0; sleep 5; done; exit 1
                        """),
            Requirement(id: "brew", title: "Homebrew", detail: "Installa Python e gli strumenti del driver Vulkan.", need: .always,
                        check: { (Paths.exists(brew), Paths.exists(brew) ? "installato" : "manca") },
                        install: """
                        set -e
                        URL=$(curl -fsSL https://api.github.com/repos/Homebrew/brew/releases/latest | /usr/bin/python3 -c 'import json,sys; print([a["browser_download_url"] for a in json.load(sys.stdin)["assets"] if a["name"].endswith(".pkg")][0])')
                        echo "Scarico $URL"
                        curl -fL "$URL" -o /tmp/RecompStudio-Homebrew.pkg
                        """ + "\n" + asRoot("installer -pkg /tmp/RecompStudio-Homebrew.pkg -target /")),
            Requirement(id: "python", title: "Python 3.13", detail: "Per il traduttore del framework.", need: .always,
                        check: { let r = Runner.capture("/opt/homebrew/bin/python3.13 --version"); return (r.status == 0, r.status == 0 ? r.output : "manca") },
                        install: "\(brew) install python@3.13"),
            Requirement(id: "framework", title: "Recomp-Framework", detail: "Il traduttore e il runtime, in \(fw.path).", need: .always,
                        check: {
                            guard Paths.frameworkReady else { return (false, "da scaricare") }
                            let r = Runner.capture("git -C \(sh(fw)) log -1 --format='%h · %cr'")
                            return (true, r.status == 0 ? "aggiornato a " + r.output : "pronto")
                        },
                        install: "mkdir -p \(sh(Paths.workspace)) && git clone https://github.com/NightSightProductions/Recomp-Framework.git \(sh(fw))"),
            Requirement(id: "venv", title: "Ambiente Python", detail: "capstone 5.0.6 e lief 0.16.6.", need: .always,
                        check: {
                            let r = Runner.capture("\(sh(Paths.venvPython)) -c 'import capstone, lief; print(\"capstone\", capstone.__version__, \"· lief\", lief.__version__)'")
                            return (r.status == 0, r.status == 0 ? r.output : "da creare")
                        },
                        install: "rm -rf \(sh(venv)) && /opt/homebrew/bin/python3.13 -m venv \(sh(venv)) && \(sh(venv))/bin/pip install -q --upgrade pip && \(sh(venv))/bin/pip install capstone==5.0.6 lief==0.16.6"),
            Requirement(id: "kktools", title: "Strumenti del driver Vulkan", detail: "llvm, libclc, spirv-llvm-translator, meson, ninja.", need: .vulkan,
                        check: {
                            let have = Set(Runner.capture("\(brew) list --formula -1 2>/dev/null").output.split(separator: "\n").map(String.init))
                            let missing = ["llvm", "libclc", "spirv-llvm-translator", "meson", "ninja"].filter { !have.contains($0) }
                            return (missing.isEmpty, missing.isEmpty ? "installati" : "mancano " + missing.joined(separator: ", "))
                        },
                        install: "\(brew) install llvm libclc spirv-llvm-translator meson ninja"),
            Requirement(id: "vulkansdk", title: "Vulkan SDK", detail: "Il loader Vulkan in /usr/local/lib.", need: .vulkan,
                        check: { let ok = Paths.exists("/usr/local/lib/libvulkan.1.dylib"); return (ok, ok ? "installato" : "manca") },
                        install: """
                        set -e
                        T=$(mktemp -d); cd "$T"
                        echo "Scarico il Vulkan SDK da LunarG…"
                        if curl -fL https://sdk.lunarg.com/sdk/download/latest/mac/vulkan_sdk.zip -o sdk.zip; then
                          ditto -x -k sdk.zip .
                        else
                          curl -fL https://sdk.lunarg.com/sdk/download/latest/mac/vulkan_sdk.dmg -o sdk.dmg
                          hdiutil attach -nobrowse -mountpoint "$T/mnt" sdk.dmg >/dev/null
                        fi
                        APP=$(find "$T" -maxdepth 3 -name '*.app' | head -1)
                        [ -n "$APP" ] || { echo "Installer non trovato nel pacchetto"; exit 1; }
                        EXE="$APP/Contents/MacOS/$(/usr/bin/defaults read "$APP/Contents/Info" CFBundleExecutable)"
                        echo "Installo con $EXE"
                        cat > "$T/install.sh" <<EOF
                        "$EXE" --root "$HOME/VulkanSDK" --accept-licenses --default-answer --confirm-command install com.lunarg.vulkan.core com.lunarg.vulkan.usr
                        EOF
                        /usr/bin/osascript -e "do shell script \\"/bin/zsh $T/install.sh\\" with administrator privileges"
                        """),
            Requirement(id: "rosetta", title: "Rosetta 2", detail: "Solo per la verifica facoltativa delle istruzioni.", need: .optional,
                        check: { let r = Runner.capture("arch -x86_64 /usr/bin/true"); return (r.status == 0, r.status == 0 ? "installata" : "non installata") },
                        install: asRoot("softwareupdate --install-rosetta --agree-to-license")),
            Requirement(id: "openssl", title: "OpenSSL 3", detail: "Facoltativo: certificati per i giochi online.", need: .optional,
                        check: { let ok = Paths.exists("/opt/homebrew/opt/openssl@3/lib/libcrypto.a"); return (ok, ok ? "installato" : "non installato") },
                        install: "\(brew) install openssl@3"),
        ]
    }
}
