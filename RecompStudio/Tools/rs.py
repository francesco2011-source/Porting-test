#!/usr/bin/env python3
"""Recomp Studio project tool. Run it from a game project folder (the `./rs` wrapper does).

  ./rs status                  where the project stands
  ./rs analyze [--deep]        feasibility report      -> .recomp/REPORT.md, .recomp/analysis.json
  ./rs build [--clean]         translate if needed, compile, package -> .recomp/build.log, .recomp/ERRORS.md
  ./rs run [--seconds N]       start the game for N seconds (default 45), collect its log -> .recomp/runs/<time>/
  ./rs test [--seconds N]      build, then run
  ./rs errors [--json]         the readable errors of the last build and run
  ./rs handoff                 write CLAUDE.md and .recomp/TASK.md for Claude Code
  ./rs history                 the test runs so far

Exit status: 0 when the step succeeded (for run/test: the game did not crash and logged no blocking error).
"""
import datetime, json, os, re, shutil, signal, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import rs_analyze  # noqa: E402

PROJ = os.getcwd()
META = os.path.join(PROJ, ".recompstudio.json")
OUT = os.path.join(PROJ, ".recomp")

def load():
    if not os.path.exists(META):
        sys.exit("rs: no .recompstudio.json here: run it from a Recomp Studio project folder")
    with open(META) as f: p = json.load(f)
    p.setdefault("target", "win64")
    return p

def framework():
    for line in open(os.path.join(PROJ, "Makefile")):
        m = re.match(r"\s*FW\s*=\s*(.+)", line)
        if m: return m.group(1).strip()
    return os.path.expanduser("~/RecompStudio/Recomp-Framework")

def python():
    v = os.path.expanduser("~/RecompStudio/venv/bin/python3")
    return v if os.path.exists(v) else sys.executable

def now(): return datetime.datetime.now().strftime("%Y%m%d-%H%M%S")

def say(s=""): print(s, flush=True)

# ----------------------------------------------------------------------------------------------------------------
# readable errors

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
            hint = ("Errore nel codice C generato dal traduttore: di solito un'istruzione tradotta male. Va corretto in tools/recomp64.py "
                    "del framework, oppure sostituendo l'istruzione con patches.txt." if gen else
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
            if "No module named" in last: hint = "Manca un modulo Python: in Recomp Studio usa Configurazione › Ambiente Python › Crea."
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
                               "void I_%s(CPU *c) nel runtime del framework." % (dll or "di sistema", rs_analyze.cname(name)),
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

# ----------------------------------------------------------------------------------------------------------------
# steps

def stream(cmd, log, env=None, timeout=None):
    """Run cmd, echo and save its output. Returns (status, text, timed_out)."""
    os.makedirs(os.path.dirname(log), exist_ok=True)
    e = dict(os.environ); e.update(env or {})
    e["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + e.get("PATH", "")
    buf = []
    with open(log, "w") as lf:
        p = subprocess.Popen(cmd, cwd=PROJ, env=e, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                             errors="replace", bufsize=1, start_new_session=True, shell=isinstance(cmd, str))
        t0 = time.time()
        timed_out = False
        import selectors
        sel = selectors.DefaultSelector()
        sel.register(p.stdout, selectors.EVENT_READ)
        while True:
            if timeout and not timed_out and time.time() - t0 > timeout:
                timed_out = True
                try: os.killpg(p.pid, signal.SIGTERM)
                except OSError: pass
                try: p.wait(5)
                except subprocess.TimeoutExpired:
                    try: os.killpg(p.pid, signal.SIGKILL)
                    except OSError: pass
            if sel.select(0.5):
                line = p.stdout.readline()
                if not line:
                    if p.poll() is not None: break
                    continue
                sys.stdout.write(line); sys.stdout.flush()
                lf.write(line); buf.append(line)
            elif p.poll() is not None:
                rest = p.stdout.read()
                if rest: sys.stdout.write(rest); lf.write(rest); buf.append(rest)
                break
        p.wait()
    return p.returncode, "".join(buf), timed_out

def needs_gen(p):
    tables = os.path.join(PROJ, "gen", "tables.c")
    if not os.path.exists(tables): return True
    t = os.path.getmtime(tables)
    for f in ("native.txt", "patches.txt", "hle.txt", "probes.txt"):
        fp = os.path.join(PROJ, f)
        if os.path.exists(fp) and os.path.getmtime(fp) > t: return True
    return False

def cmd_build(args):
    p = load()
    os.makedirs(OUT, exist_ok=True)
    py = "PYTHON=" + python()
    jobs = str(max(2, os.cpu_count() or 4))
    if "--clean" in args:
        subprocess.run(["make", "clean"], cwd=PROJ)
        shutil.rmtree(os.path.join(PROJ, "gen"), ignore_errors=True)
    steps = []
    if needs_gen(p): steps.append(("traduzione", ["make", "gen", py]))
    steps.append(("compilazione", ["make", "-j" + jobs, "app", py]))
    if p["target"] == "mac32": steps.append(("pacchetto", ["make", "bundle", py]))
    if p["target"] == "win64" and not p.get("openGL") and not os.path.isdir(os.path.join(PROJ, "build", "kosmickrisp")):
        say("⚠️  Driver Vulkan non ancora compilato (make kosmickrisp): l'app sarà creata senza.")
    full, status = "", 0
    log = os.path.join(OUT, "build.log")
    for name, c in steps:
        say("▶︎ %s: %s" % (name, " ".join(c)))
        st, text, _ = stream(c, log + ".part")
        full += text
        if st != 0: status = st; break
    with open(log, "w") as f: f.write(full)
    try: os.remove(log + ".part")
    except OSError: pass
    errs = parse_build(full)
    save_errors("build", errs, status)
    summary("Build", errs, ok=status == 0)
    return 0 if status == 0 else 1

def run_command(p, shot):
    proj_build = os.path.join(PROJ, "build")
    env = {}
    if p["target"] == "win64":
        binary = os.path.join(proj_build, p["appName"] + ".app", "Contents", "MacOS", p["appName"])
        env[p.get("envPrefix", "GAME") + "_GAME_DIR"] = p["gameFolder"]
        if p.get("openGL"): env.update(RT_GL_SCREENSHOT="300", RT_GL_SCREENSHOT_FILE=shot + ".ppm")
        else: env.update(RT_SCREENSHOT="300", RT_SCREENSHOT_FILE=shot + ".ppm")
        cmd = [binary, os.path.join(p["gameFolder"], p["exe"]), p["gameFolder"]]
    else:
        binary = os.path.join(proj_build, p["appName"])
        res = os.path.join(p["appBundle"], "Contents", "Resources") if p.get("appBundle") else p["gameFolder"]
        env.update(RT32_SHOT="300", RT32_SHOT_DIR=os.path.dirname(shot))
        cmd = [binary, "orig.bin", res]
    return binary, cmd, env

def cmd_run(args):
    p = load()
    secs = 45
    if "--seconds" in args: secs = int(args[args.index("--seconds") + 1])
    extra_env = {}
    for a in args:
        if re.match(r"^[A-Z][A-Z0-9_]*=", a):
            k, v = a.split("=", 1); extra_env[k] = v
    run_dir = os.path.join(OUT, "runs", now())
    n = 1
    while os.path.exists(run_dir):
        n += 1; run_dir = os.path.join(OUT, "runs", "%s-%d" % (now(), n))
    binary, cmd, env = run_command(p, os.path.join(run_dir, "frame"))
    env.update(extra_env)
    if not os.path.exists(binary):
        say("✗ L'app non è compilata: esegui prima ./rs build"); return 2
    os.makedirs(run_dir, exist_ok=True)
    logf = os.path.join(os.path.expanduser("~/Library/Logs"), p.get("logName", "") + ".log")
    pos = os.path.getsize(logf) if os.path.exists(logf) else 0
    say("▶︎ avvio per %d s: %s" % (secs, " ".join(cmd)))
    t0 = time.time()
    st, text, timed_out = stream(cmd, os.path.join(run_dir, "run.log"), env=env, timeout=secs)
    elapsed = time.time() - t0
    if os.path.exists(logf) and os.path.getsize(logf) > pos:
        with open(logf, errors="replace") as f:
            f.seek(pos); extra = f.read()
        if extra.strip() and extra.strip() not in text:
            text += "\n" + extra
            with open(os.path.join(run_dir, "game.log"), "w") as f: f.write(extra)
    errs = parse_run(text)
    frames = [f for f in os.listdir(run_dir) if f.startswith(("frame", "shot_"))]
    crashed = any(e["category"] == "crash" for e in errs) or (st not in (0, None) and not timed_out)
    if timed_out and not crashed: outcome = "in esecuzione allo scadere (%d s)" % secs
    elif crashed: outcome = "crash dopo %.0f s (codice %s)" % (elapsed, st)
    else: outcome = "uscito da solo dopo %.0f s (codice %s)" % (elapsed, st)
    blockers = [e for e in errs if e["severity"] in ("blocker", "error")]
    result = dict(time=os.path.basename(run_dir), seconds=round(elapsed, 1), status=st, timed_out=timed_out, crashed=crashed,
                  frame_captured=bool(frames), outcome=outcome, errors=len(errs), blockers=len(blockers),
                  missing=len([e for e in errs if e["category"] == "funzione mancante"]))
    prev = history()
    with open(os.path.join(run_dir, "result.json"), "w") as f: json.dump(result, f, indent=1)
    with open(os.path.join(run_dir, "errors.json"), "w") as f: json.dump(errs, f, indent=1, ensure_ascii=False)
    # compare with the previous run
    diff = ""
    if prev:
        try:
            with open(os.path.join(OUT, "runs", prev[-1]["time"], "errors.json")) as f: old = {e["key"] for e in json.load(f)}
            new = {e["key"] for e in errs}
            fixed, added = len(old - new), len(new - old)
            diff = "Rispetto al test precedente: %d problemi risolti, %d nuovi." % (fixed, added)
            result["fixed"], result["new"] = fixed, added
            with open(os.path.join(run_dir, "result.json"), "w") as f: json.dump(result, f, indent=1)
        except OSError:
            pass
    save_errors("run", errs, 0 if not crashed else 1, extra="Esito: %s. Frame catturato: %s. %s" % (outcome, "sì" if frames else "no", diff))
    say("")
    say("Esito: " + outcome + ("  ·  frame 300 catturato" if frames else ""))
    if diff: say(diff)
    summary("Test", errs, ok=not crashed and not blockers)
    return 0 if not crashed and not blockers else 1

def cmd_test(args):
    if cmd_build([a for a in args if a == "--clean"]) != 0: return 1
    return cmd_run(args)

def history():
    d = os.path.join(OUT, "runs")
    out = []
    if not os.path.isdir(d): return out
    for t in sorted(os.listdir(d)):
        try:
            with open(os.path.join(d, t, "result.json")) as f: out.append(json.load(f))
        except OSError:
            pass
    return out

def save_errors(kind, errs, status, extra=""):
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "%s_errors.json" % kind), "w") as f:
        json.dump(dict(status=status, time=now(), note=extra, errors=errs), f, indent=1, ensure_ascii=False)
    write_errors_md()

def write_errors_md():
    parts = []
    for kind, title in (("build", "Errori di build"), ("run", "Errori all'avvio (ultimo test)")):
        fp = os.path.join(OUT, "%s_errors.json" % kind)
        if os.path.exists(fp):
            with open(fp) as f: d = json.load(f)
            parts.append(errors_md(title, d["errors"], d.get("note", "")))
    with open(os.path.join(OUT, "ERRORS.md"), "w") as f: f.write("\n".join(parts) or "Nessun log ancora.\n")

def summary(what, errs, ok):
    c = {s: len([e for e in errs if e["severity"] == s]) for s in ("blocker", "error", "warning")}
    say("%s %s: %d bloccanti, %d errori, %d avvisi  →  dettagli in .recomp/ERRORS.md" % ("✓" if ok else "✗", what, c["blocker"], c["error"], c["warning"]))
    for e in [e for e in errs if e["severity"] in ("blocker", "error")][:8]:
        say("   · [%s] %s%s" % (e["category"], e["title"], ("  (" + e["where"] + ")") if e["where"] else ""))

def cmd_errors(args):
    if "--json" in args:
        out = {}
        for kind in ("build", "run"):
            fp = os.path.join(OUT, "%s_errors.json" % kind)
            if os.path.exists(fp):
                with open(fp) as f: out[kind] = json.load(f)
        print(json.dumps(out, indent=1, ensure_ascii=False)); return 0
    fp = os.path.join(OUT, "ERRORS.md")
    print(open(fp).read() if os.path.exists(fp) else "Nessun errore registrato: esegui ./rs build o ./rs test.")
    return 0

def cmd_analyze(args):
    p = load()
    os.makedirs(OUT, exist_ok=True)
    src = p["sourcePath"]
    r = rs_analyze.analyze(src, framework(), "--deep" in args, binary=src)
    with open(os.path.join(OUT, "analysis.json"), "w") as f: json.dump(r, f, indent=1, ensure_ascii=False)
    with open(os.path.join(OUT, "REPORT.md"), "w") as f: f.write(rs_analyze.markdown(r))
    say("Verdetto: %s (%d/100) → .recomp/REPORT.md" % (r["verdict"], r["score"]))
    return 0

def cmd_status(args):
    p = load()
    b = os.path.join(PROJ, "build")
    app = os.path.join(b, p["appName"] + ".app")
    say("%s (%s)" % (p["name"], p["target"]))
    say("  tradotto:       %s" % ("sì" if os.path.exists(os.path.join(PROJ, "gen", "tables.c")) else "no"))
    if p["target"] == "win64" and not p.get("openGL"):
        say("  driver Vulkan:  %s" % ("sì" if os.path.isdir(os.path.join(b, "kosmickrisp")) else "no (make kosmickrisp)"))
    say("  app:            %s" % ("sì" if os.path.exists(app) else "no"))
    h = history()
    if h: say("  ultimo test:    %s — %s" % (h[-1]["time"], h[-1]["outcome"]))
    return 0

def cmd_history(args):
    for r in history():
        say("%s  %-40s  bloccanti %d  mancanti %d%s" % (r["time"], r["outcome"], r["blockers"], r["missing"],
                                                       ("  (+%d risolti, %d nuovi)" % (r["fixed"], r["new"])) if "fixed" in r else ""))
    return 0

# ----------------------------------------------------------------------------------------------------------------
# Claude Code hand-off

def cmd_handoff(args):
    p = load()
    fw = framework()
    os.makedirs(OUT, exist_ok=True)
    if not os.path.exists(os.path.join(OUT, "REPORT.md")): cmd_analyze([])
    write_errors_md()
    win = p["target"] == "win64"
    src = "game.c" if win else "game32.c"
    h = history()
    last = h[-1]["outcome"] if h else "nessun test ancora"
    try:
        with open(os.path.join(OUT, "analysis.json")) as f: a = json.load(f)
        verdict = "%s (%d/100)" % (a["verdict"], a["score"])
    except Exception:
        verdict = "—"
    claude_md = f"""# {p['name']}: Recomp-Framework port (Recomp Studio project)

This folder ports **{p['name']}** to Apple Silicon with [Recomp-Framework]({fw}): the game's
{'Windows x86-64 executable' if win else '32-bit Intel Mac executable'} is statically translated to C, compiled for arm64
and linked with a native runtime that implements the original platform on macOS.
Communicate with the user **in Italian**.

## Paths
- Project (this folder): `{PROJ}`
- Framework (translator + runtime, a git checkout): `{fw}`
- The user's game copy (READ ONLY, never modify or copy it into the repo): `{p['gameFolder']}`
- Original executable: `{p['sourcePath']}` (linked as `{'orig.exe' if win else 'orig.bin'}`)

## The loop: fix → rebuild → test
Use the project tool, never raw make unless needed:
- `./rs test` — translate if needed, build, run the game for 45 s, parse logs. Exit 0 = no crash and no blocking error.
- `./rs build` / `./rs run --seconds 90 [VAR=value ...]` — the two halves. Runtime switches go as VAR=value (e.g. `RT_WATCHDOG=10`).
- `./rs errors` — readable errors of the last build and run (also in `.recomp/ERRORS.md`, JSON in `.recomp/*_errors.json`).
- `./rs history` — outcome of every test, with problems fixed/new since the previous one.
- Raw logs: `.recomp/build.log`, `.recomp/runs/<time>/run.log`. A captured frame (`frame.ppm` / `shot_300.png`) means the game rendered.
- The Vulkan driver (`make kosmickrisp`) takes up to an hour: don't rebuild it, and never run `make clean` (it deletes it).

## Where fixes go
{"- **Missing Windows function** (`[rt] unimplemented import dll!Name`): implement `void I_<dll>_dll_<Name>(CPU *c)` in the framework's `runtime/` (the file for that area: files.c, kernel32.c, user32.c, window.c, system.c …). Arguments: `A0..A3` (rcx, rdx, r8, r9), `AN(n)` for n ≥ 4, floats `AF(n)`/`AD(n)`; return with `RET(v)`. Guest pointers are host pointers: `PTR(a)`. Follow the neighbouring implementations and Win32 semantics." if win else "- **Missing system function** (`[rt] unimplemented import _name`): implement `void I_<cname>(CPU *c)` in `mac32/runtime/` (libc2.c, cf.c, shims.c …). Arguments: `ARG(i)` (stack), return with `RET(v)`."}
{"- **Game-specific behaviour**: `game.c` (settings block is managed by Recomp Studio: edit the fields from the app, or keep the markers), `native.txt` (guest function → native replacement: `address name`), `patches.txt` (single instruction → C: `address code`, registers as `C.<reg>`). Changes to these trigger re-translation automatically." if win else "- **Engine hooks**: `game32.c` (`game32_start`, `game32_frame`, input hooks; call engine symbols with `guest_func(\"_Sym\")` + `guest_call`). Engine functions that talked to the old OS: replace via `hle.txt` (`address name`) and define `H_<name>(CPU *c)`. `.recomp/REPORT.md` lists likely entry points; `nm -arch i386 orig.bin` lists all symbols."}
- **Translator problems** (`unsupported instruction`, `call to untranslated code`, wrong C in `gen/`): `{fw}/{'tools/recomp64.py' if win else 'mac32/tools/recomp32.py'}`. After changing it, delete `gen/` so `./rs build` re-translates.
- **Crashes** (`[rt] signal …`): `native pc in …` means the bug is in the runtime; otherwise it's in translated code at the guest function shown. The stack lists guest return addresses. Use `RT_WATCHDOG=10` for hangs and `--probes` / `rt_watch` (see the framework README, "Diagnostics").
- The framework README (`{fw}/README.md`) documents every option and diagnostic switch: read it before larger changes.

## Rules
- Make one focused change at a time, then `./rs test`. Don't stop at the first green build: check the run outcome.
- Keep framework changes general (they should work for any game) and commit them in the framework repo on a branch named `recompstudio/{p['appName']}`; commit project changes here. Never force-push or rewrite history.
- Never modify the user's game files. Never disable checks to hide errors.
- Keep `.recomp/NOTES.md` updated: what you tried, what worked, what's next. Read it first when you start.

## Current status
- Feasibility: {verdict} — details in `.recomp/REPORT.md`
- Last test: {last}
- Errors: `.recomp/ERRORS.md`
"""
    with open(os.path.join(PROJ, "CLAUDE.md"), "w") as f: f.write(claude_md)
    os.makedirs(os.path.join(PROJ, ".claude"), exist_ok=True)
    settings = os.path.join(PROJ, ".claude", "settings.json")
    if not os.path.exists(settings):
        with open(settings, "w") as f:
            json.dump({"permissions": {"allow": ["Bash(./rs:*)", "Bash(make gen:*)", "Bash(make app:*)", "Bash(make -j*)",
                                                 "Bash(nm:*)", "Bash(otool:*)", "Bash(git status:*)", "Bash(git diff:*)",
                                                 "Bash(git log:*)", "Read(%s/**)" % fw, "Edit(%s/**)" % fw],
                                       "deny": ["Bash(make clean:*)", "Edit(%s/**)" % p["gameFolder"]]}}, f, indent=2)
    notes = os.path.join(OUT, "NOTES.md")
    if not os.path.exists(notes):
        with open(notes, "w") as f: f.write("# Note di lavoro\n\n(Claude Code aggiorna questo file a ogni sessione.)\n")
    goal = "far partire il gioco fino al primo frame senza crash" if not h or h[-1].get("crashed") or not h[-1].get("frame_captured") else \
           "ridurre gli errori rimasti e migliorare stabilità e prestazioni"
    task = f"""Leggi CLAUDE.md, .recomp/NOTES.md, .recomp/REPORT.md e .recomp/ERRORS.md.

Obiettivo di questa sessione: {goal} per {p['name']}.

Lavora a cicli: scegli il problema bloccante più importante in .recomp/ERRORS.md, trova la causa (nel runtime del
framework, nel traduttore o nei file del progetto), correggilo, poi esegui `./rs test` e confronta l'esito con quello
precedente (`./rs history`). Ripeti finché l'obiettivo è raggiunto o finché sei bloccato da qualcosa che richiede una
decisione mia. Aggiorna .recomp/NOTES.md a ogni ciclo. Alla fine riassumimi in italiano cosa hai cambiato, l'esito
dell'ultimo test e i prossimi passi.
"""
    with open(os.path.join(OUT, "TASK.md"), "w") as f: f.write(task)
    say("✓ Pacchetto per Claude Code pronto: CLAUDE.md, .claude/settings.json, .recomp/TASK.md")
    say("  Avvio: cd %s && claude --add-dir %s \"$(cat .recomp/TASK.md)\"" % (PROJ, fw))
    return 0

COMMANDS = dict(status=cmd_status, analyze=cmd_analyze, build=cmd_build, run=cmd_run, test=cmd_test, errors=cmd_errors,
                handoff=cmd_handoff, history=cmd_history)

def main():
    a = sys.argv[1:]
    if not a or a[0] not in COMMANDS:
        print(__doc__); return 2
    return COMMANDS[a[0]](a[1:])

if __name__ == "__main__":
    sys.exit(main() or 0)
