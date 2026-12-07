#!/usr/bin/env python3
"""Recomp Studio: build and game logs turned into readable errors (Italian), for the app, the user and Claude Code."""
import os, re
import rs_analyze

PROJ = os.getcwd()   # the project's Sorgente folder (set by rs.py)

# # readable errors

def E(sev, cat, title, detail="", hint="", where="", raw=None, key=None):
    return dict(severity=sev, category=cat, title=title, detail=detail, hint=hint, where=where, raw=raw or [], count=1,
                key=key or "%s|%s|%s" % (cat, title, where))

def snippet(path, line, ctx=3):
    try:
        with open(path, errors="replace") as f: lines = f.readlines()
    except OSError:
        return []
    a, b = max(0, line - 1 - ctx), min(len(lines), line + ctx)
    return ["%s%5d | %s" % (">" if i + 1 == line else " ", i + 1, lines[i].rstrip("\n")) for i in range(a, b)]

def parse_build(text):
    errs = []
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        l = lines[i]
        m = re.match(r"^(.+?):(\d+):(\d+): (fatal error|error): (.+)$", l)
        if m:
            path, ln, col, kind, msg = m.groups()
            p = path if os.path.isabs(path) else os.path.join(PROJ, path)
            gen = "/gen" in p or p.startswith("gen/")
            hint = ("Errore nel codice C generato dal traduttore: di solito un'istruzione tradotta male. Si aggira nel gioco, "
                    "sostituendo l'istruzione con patches.txt o la funzione con native.txt + fix.c (il framework resta l'originale)." if gen else
                    "Errore di compilazione: correggi il file indicato.")
            if "undeclared identifier" in msg and "I_" in msg: hint = "Funzione del runtime non dichiarata."
            errs.append(E("error", "compilazione", msg, where="%s:%s:%s" % (os.path.relpath(p, PROJ) if p.startswith(PROJ) else p, ln, col),
                          hint=hint, raw=snippet(p, int(ln))))
            i += 1; continue
        if l.startswith("Undefined symbols for architecture"):
            syms = []
            j = i + 1
            while j < len(lines) and (lines[j].startswith(" ") or lines[j].startswith("\t")):
                mm = re.match(r'\s+"(_[^"]+)", referenced from:', lines[j])
                if mm: syms.append(mm.group(1)[1:])
                j += 1
            for s in syms:
                errs.append(E("error", "collegamento", "Simbolo non definito: " + s,
                              hint="Una funzione dichiarata ma mai scritta. Se inizia con H_ o è in native.txt/hle.txt, va definita in " +
                                   "game.c / game32.c.", key="link|" + s))
            i = j; continue
        m = re.match(r"^duplicate symbol '?_?([^' ]+)'? in:", l)
        if m:
            errs.append(E("error", "collegamento", "Simbolo definito due volte: " + m.group(1),
                          hint="La stessa funzione esiste nel runtime e nel progetto: tienine una sola.")); i += 1; continue
        if l.startswith("Traceback (most recent call last)"):
            j = i + 1
            while j < len(lines) and (lines[j].startswith(" ") or not lines[j].strip()): j += 1
            last = lines[j] if j < len(lines) else ""
            frames = [x.strip() for x in lines[i + 1:j] if x.strip().startswith("File ")]
            where = frames[-1] if frames else ""
            hint = "Il traduttore Python si è fermato. Il punto esatto è nello stack: spesso un'istruzione o una struttura dell'exe che non conosce."
            if "No module named" in last: hint = "Manca un modulo Python: in Recomp Studio premi «Installa» nella scheda Strumenti."
            errs.append(E("error", "traduzione", last.strip() or "Errore del traduttore", where=where, hint=hint, raw=lines[i:j + 1][-14:]))
            i = j + 1; continue
        m = re.match(r"^UNSUPPORTED: (\{.*\})", l)
        if m:
            try:
                import ast
                d = ast.literal_eval(m.group(1))
            except Exception:
                d = {}
            if d:
                top = ", ".join("%s ×%d" % (k, v) for k, v in list(d.items())[:12])
                errs.append(E("warning", "traduzione", "%d tipi di istruzioni non supportate" % len(d), detail=top,
                              hint="Queste istruzioni diventano un arresto (bad_insn) se eseguite. Se sono AVX in percorsi scelti con CPUID, spesso non vengono mai eseguite. "
                                   "Altrimenti vanno aggiunte al traduttore o sostituite con patches.txt.", key="unsupported"))
            i += 1; continue
        m = re.match(r"^translated (\d+) functions", l)
        if m:
            errs.append(E("info", "traduzione", l.strip(), key="translated")); i += 1; continue
        m = re.match(r"^(?:clang(?:\+\+)?: )?(?:fatal )?error: (.+)$", l)
        if m:
            errs.append(E("error", "compilazione", m.group(1).strip(), hint="Errore del compilatore senza un file preciso: vedi le righe del log qui sotto.",
                          raw=lines[max(0, i - 3):i + 3])); i += 1; continue
        m = re.match(r"^ld: (.+)$", l)
        if m and "warning" not in l:
            errs.append(E("error", "collegamento", m.group(1).strip(), hint="Il linker non è riuscito a creare l'eseguibile.", raw=lines[max(0, i - 6):i + 1])); i += 1; continue
        if "No rule to make target" in l:
            errs.append(E("error", "make", l.strip(), hint="Manca un file richiesto dal Makefile (ad esempio orig.exe non punta più al gioco, o il traduttore non ha generato gen/)."))
        elif "invalid active developer path" in l or "xcrun: error" in l:
            errs.append(E("error", "strumenti", l.strip(), hint="Installa gli Xcode Command Line Tools: xcode-select --install"))
        elif re.search(r"ERROR: (Dependency|Program) .* not found", l):
            errs.append(E("error", "driver vulkan", l.strip(), hint="Installa gli strumenti del driver Vulkan (Configurazione) e il Vulkan SDK."))
        elif "libvulkan.1.dylib" in l and ("No such file" in l or "cannot" in l):
            errs.append(E("error", "driver vulkan", l.strip(), hint="Installa il Vulkan SDK di LunarG con l'opzione System Global Installation."))
        elif "No space left on device" in l:
            errs.append(E("error", "sistema", "Disco pieno", hint="Libera spazio: le build di giochi grandi occupano diversi GB."))
        elif "errSecInternalComponent" in l or ("codesign" in l and "error" in l.lower()):
            errs.append(E("error", "firma", l.strip(), hint="La firma ad hoc dell'app non è riuscita."))
        elif re.match(r"^make(\[\d+\])?: \*\*\* ", l):
            errs.append(E("info", "make", l.strip(), key="make|" + l.strip()))
        i += 1
    return merge(errs)

CRASH_SIG = {4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 7: "SIGBUS", 8: "SIGFPE", 10: "SIGBUS", 11: "SIGSEGV"}

def undecorate(t):
    """'.?AVruntime_error@std@@' -> 'std::runtime_error' (simple MSVC type names)."""
    m = re.match(r"\.\?A[VU](.+?)@@$", t)
    return "::".join(reversed(m.group(1).split("@"))) if m else t

def parse_run(text):
    errs = []
    lines = text.splitlines()
    for i, l in enumerate(lines):
        nxt = lines[i + 1:i + 4]
        m = re.search(r"\[rt\] unimplemented import (\S+)", l)
        if m:
            name = m.group(1)
            dll, _, fn = name.partition("!")
            errs.append(E("warning", "funzione mancante", name,
                          hint="Il gioco ha chiamato una funzione %s che il runtime non implementa (ha ricevuto 0). Va scritta come "
                               "void I_%s(CPU *c) in Sorgente/fix.c (il framework resta l'originale)." % (dll or "di sistema", rs_analyze.cname(name)),
                          key="unimpl|" + name)); continue
        m = re.search(r"\[rt\] unsupported instruction at (0x[0-9a-f]+): (.+?) \(function (0x[0-9a-f]+)\)", l)
        if m:
            errs.append(E("blocker", "istruzione non supportata", "%s a %s" % (m.group(2), m.group(1)), where="funzione " + m.group(3),
                          hint="Il gioco ha eseguito un'istruzione che il traduttore non gestisce. Aggiungila a tools/recomp64.py o sostituiscila con patches.txt.",
                          raw=[l] + nxt)); continue
        m = re.search(r"\[rt\] (indirect call to unknown address|call to untranslated code|jump table miss)[: ]*(0x[0-9a-f]+)?.*", l)
        if m:
            errs.append(E("blocker", "codice non tradotto", l.split("] ", 1)[-1].strip(),
                          hint="Il gioco è saltato a codice che il traduttore non aveva trovato. Probabile funzione raggiunta solo tramite puntatore: "
                               "va aggiunta alla scoperta delle funzioni (recomp64.py) o trattata con native.txt.", raw=[l] + nxt)); continue
        m = re.search(r"\[rt\] signal (\d+) at address (\S+) \(guest function (0x[0-9a-f]+)\)", l)
        if m:
            sig = int(m.group(1))
            ctx = [x for x in lines[max(0, i - 3):i + 5] if "native pc" in x or "native lr" in x or "stack:" in x or "rax=" in x]
            regs = " ".join(ctx)
            if sig == 6 and "rcx=e06d7363" in regs:   # RaiseException(0xE06D7363, ...) that nothing caught: MSVC C++ throw
                eh = [x.strip() for x in lines[max(0, i - 12):i] if "[eh] C++ exception type" in x or "[eh] what()" in x]
                types = [x.split(": ", 1)[1] for x in eh if "exception type" in x]
                what = next((x.split("what(): ", 1)[1] for x in eh if "what()" in x), "")
                title = "Eccezione C++ non gestita" + (" %s" % undecorate(types[0]) if types else " (codice 0xE06D7363)") + (": «%s»" % what if what else "")
                errs.append(E("blocker", "eccezione c++", title, where="lanciata dalla funzione del gioco " + m.group(3),
                              hint="Il gioco ha lanciato un'eccezione C++ e nessun catch l'ha presa: quasi sempre è la conseguenza di un errore "
                                   "precedente (una funzione mancante che ha restituito 0, un file non trovato, la grafica che non parte). "
                                   "Guarda gli avvisi qui sotto e la fine del log. Il tipo dell'eccezione è nel ThrowInfo passato a RaiseException "
                                   "(quarto argomento, gli argomenti dell'eccezione); try/catch tradotti sono in runtime/cxxeh.c.",
                              raw=eh + [l] + ctx, key="cxx|%s" % m.group(3))); continue
            errs.append(E("blocker", "crash", "%s su indirizzo %s" % (CRASH_SIG.get(sig, "segnale %d" % sig), m.group(2)),
                          where="funzione del gioco " + m.group(3),
                          hint="Il gioco è andato in crash. Le righe 'native pc' dicono se è successo nel runtime (bug di una funzione Windows) o nel codice tradotto. "
                               "Lo stack contiene gli indirizzi delle funzioni chiamanti.", raw=[l] + ctx, key="crash|%s|%s" % (sig, m.group(3)))); continue
        m = re.search(r"\[win32\] LoadLibrary\((.+?)\) -> not available", l)
        if m:
            errs.append(E("warning", "dll mancante", "LoadLibrary(%s)" % m.group(1),
                          hint="Il gioco cerca una DLL che non esiste nel runtime. Se è una DLL del gioco con codice, va tradotta come modulo; se è di sistema, va implementata.",
                          key="loadlib|" + m.group(1).lower())); continue
        m = re.search(r"\[win32\] GetProcAddress\((.+?), (.+?)\) -> not (implemented|exported)", l)
        if m:
            errs.append(E("warning", "funzione mancante", "%s!%s (caricata dinamicamente)" % (m.group(1), m.group(2)),
                          hint="Funzione richiesta a run time con GetProcAddress: va implementata nel runtime come gli altri import.",
                          key="gpa|%s|%s" % (m.group(1).lower(), m.group(2)))); continue
        m = re.search(r"\[ole32\] CoCreateInstance\((.+?)\): class not available", l)
        if m:
            errs.append(E("warning", "componente com mancante", "CoCreateInstance(%s)" % m.group(1),
                          hint="Il gioco crea un oggetto COM non implementato (spesso audio, video o input).", key="com|" + m.group(1))); continue
        m = re.search(r"\[objc\] unimplemented ([+-]\[[^\]]+\])", l)
        if m:
            errs.append(E("blocker", "metodo cocoa mancante", m.group(1), hint="Metodo Objective-C che il gioco usa e il runtime mac32 non simula (objc.c).",
                          key="objc|" + m.group(1))); continue
        if re.search(r"\[gl\] (shader|program) \d+ failed", l):
            errs.append(E("warning", "shader", l.split("] ", 1)[-1].strip(), hint="Uno shader OpenGL non compila sul profilo core di macOS.", raw=lines[i:i + 8],
                          key="glshader|" + l[:60])); continue
        if re.search(r"VK_ERROR_\w+", l):
            errs.append(E("warning", "vulkan", l.strip(), key="vk|" + re.search(r"VK_ERROR_\w+", l).group(0))); continue
        m = re.match(r"^\s*\[(\w+)\] (.+(?:not supported|failed|cannot|not available|not found).*)$", l)
        if m and m.group(1) not in ("boot",):
            errs.append(E("warning", m.group(1), m.group(2).strip(), key="gen|" + l.strip()[:90]))
    return merge(errs)

def merge(errs):
    out, idx = [], {}
    for e in errs:
        if e["key"] in idx: idx[e["key"]]["count"] += 1
        else: idx[e["key"]] = e; out.append(e)
    order = {"blocker": 0, "error": 1, "warning": 2, "info": 3}
    out.sort(key=lambda e: (order.get(e["severity"], 9), e["category"]))
    return out

SEV_IT = {"blocker": "⛔ Bloccante", "error": "❌ Errore", "warning": "⚠️ Avviso", "info": "ℹ️ Info"}

def errors_md(title, errs, extra=""):
    L = ["# " + title, ""]
    if extra: L += [extra, ""]
    real = [e for e in errs if e["severity"] != "info"]
    if not real: L.append("Nessun errore trovato.")
    for e in errs:
        L.append("### %s · %s: %s%s" % (SEV_IT.get(e["severity"], e["severity"]), e["category"], e["title"], " (×%d)" % e["count"] if e["count"] > 1 else ""))
        if e["where"]: L.append("- Dove: `%s`" % e["where"])
        if e["detail"]: L.append("- Dettagli: %s" % e["detail"])
        if e["hint"]: L.append("- Cosa significa: %s" % e["hint"])
        if e["raw"]: L += ["", "```"] + e["raw"][:16] + ["```"]
        L.append("")
    return "\n".join(L) + "\n"
