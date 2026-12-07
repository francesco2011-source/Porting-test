#!/usr/bin/env python3
"""Recomp Studio project tool. Run from a game's Sorgente folder (the `./rs` wrapper there does).

  ./rs build [--clean]          translate if needed, compile for arm64, put <Game>.app in the game folder
  ./rs run [--seconds N] [VAR=value ...]   start the game for N seconds (default 45) and collect its bugs
  ./rs test [--seconds N]       build, then run
  ./rs errors                   the readable errors of the last build and test
  ./rs history                  every test so far, with problems fixed / new
  ./rs analyze [--deep]         feasibility report
  ./rs package                  refresh the Claude Code package (done after every build and test anyway)
  ./rs regen                    rewrite Makefile and the settings block of game.c from .recompstudio.json
  ./rs status
  rs.py new PATH [--name NAME] [--workspace DIR] [--analysis DIR]
                                make a game folder from an exe, a game folder or a .app (what the app does)

The game folder (the parent of Sorgente) is organised as:
  <Game>.app   CLAUDE.md   LEGGIMI.md   Report/   Errori/   Log/   Claude/   Sorgente/   Framework -> the framework

Lines starting with "@@progress <fraction|-1> <text>" are for the app's progress bar.
Exit status: 0 when the step succeeded (run/test: no crash and no blocking error).
"""
import datetime, glob, json, os, re, selectors, shutil, signal, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import rs_analyze  # noqa: E402
import rs_errors   # noqa: E402
import rs_project  # noqa: E402

def set_source(src):
    global SRC, ROOT, META, REPORT, ERRDIR, LOGDIR, CLDIR
    SRC = os.path.abspath(src)
    ROOT = os.path.dirname(SRC)
    META = os.path.join(SRC, ".recompstudio.json")
    REPORT, ERRDIR, LOGDIR, CLDIR = (os.path.join(ROOT, d) for d in ("Report", "Errori", "Log", "Claude"))
    rs_errors.PROJ = SRC

set_source(os.getcwd())

def load():
    if not os.path.exists(META):
        sys.exit("rs: nessun .recompstudio.json qui: esegui ./rs dalla cartella Sorgente di un gioco")
    with open(META) as f: p = json.load(f)
    p.setdefault("target", "win64")
    return p

def workspace():
    """The workspace the tools live in (…/tools/rs.py), else ~/RecompStudio."""
    ws = os.path.dirname(HERE)
    return ws if os.path.basename(HERE) == "tools" else os.environ.get("RS_WORKSPACE", os.path.expanduser("~/RecompStudio"))

def framework():
    try:
        for line in open(os.path.join(SRC, "Makefile")):
            m = re.match(r"\s*FW\s*=\s*(.+)", line)
            if m: return m.group(1).strip()
    except OSError:
        pass
    return os.path.join(workspace(), "Recomp-Framework")

def python():
    v = os.path.join(workspace(), "venv", "bin", "python3")
    return v if os.path.exists(v) else sys.executable

def now(): return datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
def say(s=""): print(s, flush=True)
def progress(f, text): print("@@progress %.4f %s" % (f, text), flush=True)
def app_path(p): return os.path.join(ROOT, p["appName"] + ".app")
def rel(path): return os.path.relpath(path, ROOT)

def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f: f.write(text)

def write_json(path, obj): write(path, json.dumps(obj, indent=1, ensure_ascii=False))

# ----------------------------------------------------------------------------------------------------------------
# running commands

def stream(cmd, log, env=None, timeout=None, on_line=None, on_tick=None, before_kill=None):
    """Run cmd in SRC, echo and save its output. Returns (status, text, timed_out)."""
    os.makedirs(os.path.dirname(log), exist_ok=True)
    e = dict(os.environ); e.update(env or {})
    e["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + e.get("PATH", "")
    buf, timed_out = [], False
    with open(log, "a") as lf:
        p = subprocess.Popen(cmd, cwd=SRC, env=e, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                             errors="replace", bufsize=1, start_new_session=True)
        t0 = time.time()
        sel = selectors.DefaultSelector()
        sel.register(p.stdout, selectors.EVENT_READ)
        def emit(line):
            sys.stdout.write(line); sys.stdout.flush(); lf.write(line); buf.append(line)
            if on_line: on_line(line)
        while True:
            if timeout and not timed_out and time.time() - t0 > timeout:
                timed_out = True
                if before_kill:
                    try: before_kill(p.pid)
                    except Exception as ex: emit("(before_kill: %s)\n" % ex)
                for sig in (signal.SIGTERM, signal.SIGKILL):
                    try: os.killpg(p.pid, sig)
                    except OSError: pass
                    try: p.wait(5); break
                    except subprocess.TimeoutExpired: pass
            if on_tick: on_tick(time.time() - t0)
            if sel.select(0.5):
                line = p.stdout.readline()
                if line: emit(line); continue
                if p.poll() is not None: break
            elif p.poll() is not None:
                rest = p.stdout.read()
                if rest: emit(rest)
                break
        p.wait()
    return p.returncode, "".join(buf), timed_out

# ----------------------------------------------------------------------------------------------------------------
# build

def modules_to_gen(p):
    return [m for m in p.get("modules") or [] if not os.path.exists(os.path.join(SRC, m["dir"], "tables.c"))]

def needs_gen():
    tables = os.path.join(SRC, "gen", "tables.c")
    if not os.path.exists(tables): return True
    t = os.path.getmtime(tables)
    return any(os.path.exists(os.path.join(SRC, f)) and os.path.getmtime(os.path.join(SRC, f)) > t
               for f in ("native.txt", "patches.txt", "hle.txt", "probes.txt"))

def driver_elsewhere():
    """The Vulkan driver already built for another game (it takes up to an hour to build)."""
    for d in glob.glob(os.path.join(os.path.dirname(ROOT), "*", "Sorgente", "build", "kosmickrisp")):
        if os.path.abspath(d) != os.path.join(SRC, "build", "kosmickrisp") and os.path.exists(os.path.join(d, "libvulkan_kosmickrisp.dylib")):
            return d
    return None

def cmd_build(args):
    p = load()
    py = "PYTHON=" + python()
    jobs = "-j%d" % max(2, os.cpu_count() or 4)
    log = os.path.join(LOGDIR, "build.log")
    write(log, "Build %s\n" % now())
    # Replaced when the build ends: if it never does (app closed, Mac asleep, time limit) the package says so.
    write_json(os.path.join(ERRDIR, "build.json"), dict(status=-1, time=now(), note="", errors=[rs_errors.E(
        "error", "build", "La build non è arrivata alla fine",
        hint="Se una build è in corso, aspetta che finisca. Altrimenti è stata interrotta (app chiusa, Mac in stop, tempo scaduto): "
             "rilancia `./rs build`, riparte da dove era arrivata. Il log parziale è Log/build.log.")]))
    msg = rs_project.regen(SRC, framework())   # Makefile and compat.c follow the settings and the framework's runtime
    if msg: say(msg)
    if "--clean" in args:
        shutil.rmtree(os.path.join(SRC, "gen"), ignore_errors=True)
        for m in p.get("modules") or []: shutil.rmtree(os.path.join(SRC, m["dir"]), ignore_errors=True)
        for d in glob.glob(os.path.join(SRC, "build", "*")):
            if not d.endswith("kosmickrisp"): shutil.rmtree(d, ignore_errors=True) if os.path.isdir(d) else os.remove(d)

    stages = []   # (id, title, weight)
    need_driver = p["target"] == "win64" and not p.get("openGL") and not os.path.exists(os.path.join(SRC, "build", "kosmickrisp", "libvulkan_kosmickrisp.dylib"))
    if need_driver: stages.append(("driver", "Driver Vulkan", 50 if not driver_elsewhere() else 2))
    if needs_gen(): stages.append(("gen", "Traduzione del codice", 15))
    mods = modules_to_gen(p)
    if mods: stages.append(("modules", "Traduzione delle DLL del gioco", 4 * len(mods)))
    stages.append(("compile", "Compilazione ARM64", 33))
    stages.append(("package", "Creazione dell'app", 2))
    total_w = sum(w for _, _, w in stages)
    base = {}
    acc = 0
    for sid, _, w in stages: base[sid] = acc / total_w; acc += w
    weight = {sid: w / total_w for sid, _, w in stages}
    def prog(sid, f, text): progress(base[sid] + weight[sid] * max(0.0, min(1.0, f)), text)

    full, status = "", 0
    def run(sid, cmd, title, on_line=None, on_tick=None):
        nonlocal full
        prog(sid, 0, title)
        say("▶︎ %s" % title)
        st, text, _ = stream(cmd, log, on_line=on_line, on_tick=on_tick)
        full += text
        return st

    for sid, title, _ in stages:
        if sid == "driver":
            other = driver_elsewhere()
            if other:
                prog("driver", 0, "Driver Vulkan (copiato da un altro gioco)")
                shutil.copytree(other, os.path.join(SRC, "build", "kosmickrisp"), dirs_exist_ok=True)
                say("Driver Vulkan copiato da %s" % other)
                continue
            def drv(line):
                m = re.match(r"^\[(\d+)/(\d+)\]", line)
                if m: prog("driver", int(m.group(1)) / max(1, int(m.group(2))), "Driver Vulkan (una volta sola, fino a un'ora)")
            status = run("driver", ["make", "kosmickrisp", py], "Driver Vulkan (una volta sola, fino a un'ora)", on_line=drv)
        elif sid == "gen":
            t0 = time.time()
            chunks = [0]
            def gl(line):
                m = re.match(r"^functions: (\d+)", line) or re.match(r"^functions: (\d+)\s", line)
                if m: chunks[0] = max(1, (int(m.group(1)) + 299) // 300)
            def gt(_):
                if chunks[0]:
                    done = len([f for f in glob.glob(os.path.join(SRC, "gen", "code_*.c")) if os.path.getmtime(f) >= t0 - 1])
                    prog("gen", done / chunks[0], "Traduzione del codice (%d/%d blocchi)" % (done, chunks[0]))
            status = run("gen", ["make", "gen", py], "Traduzione del codice", on_line=gl, on_tick=gt)
        elif sid == "modules":
            for i, m in enumerate(mods):
                prog("modules", i / len(mods), "Traduzione delle DLL del gioco: %s (%d/%d)" % (m["dll"], i + 1, len(mods)))
                status = run("modules", ["make", "gen-" + m["name"], py], "Traduzione di %s" % m["dll"])
                if status != 0: break
        elif sid == "compile":
            dry = subprocess.run(["make", "-n", "app", py], cwd=SRC, capture_output=True, text=True).stdout
            total = max(1, len([l for l in dry.splitlines() if " -c " in l]))
            done = [0]
            def cl(line):
                if " -c " in line and ("clang" in line or line.startswith(("cc ", "c++ "))):
                    done[0] += 1
                    prog("compile", done[0] / total, "Compilazione ARM64 (%d/%d file)" % (min(done[0], total), total))
                elif "make_app.py" in line or "codesign" in line:
                    prog("package", 0.3, "Creazione dell'app")
            status = run("compile", ["make", jobs, "app", py], "Compilazione ARM64", on_line=cl)
        elif sid == "package":
            if p["target"] == "mac32":
                status = run("package", ["make", "bundle", py], "Creazione dell'app")
            built = os.path.join(SRC, "build", p["appName"] + ".app")
            if status == 0 and os.path.isdir(built):
                dst = app_path(p)
                shutil.rmtree(dst, ignore_errors=True)
                shutil.move(built, dst)
                say("App pronta: %s" % dst)
        if status != 0: break

    errs = rs_errors.parse_build(full)
    if status != 0 and not any(e["severity"] in ("error", "blocker") for e in errs):
        tail = [l for l in full.splitlines() if l.strip()][-15:]
        errs.insert(0, rs_errors.E("error", "build", "La build si è fermata (codice %d)" % status,
                                   hint="Nessun errore riconosciuto automaticamente: le ultime righe del log sono qui sotto, il log completo è Log/build.log.", raw=tail))
    if status == 0 and not os.path.isdir(app_path(p)):
        errs.insert(0, rs_errors.E("error", "build", "L'app non è stata creata", hint="La compilazione è terminata ma manca il pacchetto .app: guarda Log/build.log."))
        status = 1
    write_json(os.path.join(ERRDIR, "build.json"), dict(status=status, time=now(), note="", errors=errs))
    progress(1, "Build riuscita" if status == 0 else "Build non riuscita")
    summary("Build", errs, ok=status == 0)
    package(p)
    return 0 if status == 0 else 1

# ----------------------------------------------------------------------------------------------------------------
# test runs

def history():
    d = os.path.join(LOGDIR, "test")
    out = []
    for t in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        try:
            with open(os.path.join(d, t, "result.json")) as f: out.append(json.load(f))
        except OSError:
            pass
    return out

def sample_top(path, n=12):
    """The 'Sort by top of stack' lines of a macOS sample report: where the process spent its time."""
    try: lines = open(path, errors="replace").read().splitlines()
    except OSError: return []
    for i, l in enumerate(lines):
        if l.startswith("Sort by top of stack"):
            return [x.rstrip() for x in lines[i + 1:i + 1 + n] if x.strip()]
    return []

def crash_report(proc, since):
    """The newest macOS crash report (~/Library/Logs/DiagnosticReports/<proc>-*.ips) written after SINCE, summarised."""
    d = os.path.expanduser("~/Library/Logs/DiagnosticReports")
    files = [f for f in glob.glob(os.path.join(d, proc + "*.ips")) if os.path.getmtime(f) >= since - 1]
    if not files: return None
    path = max(files, key=os.path.getmtime)
    try:
        raw = open(path, errors="replace").read()
        body = json.loads(raw.split("\n", 1)[1])
    except Exception:
        return None
    exc = body.get("exception") or {}
    term = body.get("termination") or {}
    images = body.get("usedImages") or []
    lines = []
    title = ("%s %s" % (exc.get("type", "crash"), exc.get("signal", ""))).strip()
    if term.get("indicator"): lines.append("termination: %s" % term["indicator"])
    for k in ("asi", "details"):
        for v in (term.get(k) or {}).values() if isinstance(term.get(k), dict) else (term.get(k) or []):
            lines.append("  " + " ".join(v) if isinstance(v, list) else "  %s" % v)
    where = ""
    for th in body.get("threads") or []:
        if not th.get("triggered"): continue
        for fr in (th.get("frames") or [])[:14]:
            img = images[fr["imageIndex"]]["name"] if fr.get("imageIndex", -1) < len(images) and fr.get("imageIndex") is not None else "?"
            sym = fr.get("symbol") or "0x%x" % fr.get("imageOffset", 0)
            lines.append("  %s · %s" % (img, sym))
            if not where and img != "?" and not img.startswith(("libsystem", "libc++", "libdyld")): where = "%s · %s" % (img, sym)
        break
    if term.get("indicator") and "dyld" in json.dumps(term).lower(): title = "dyld: " + term["indicator"]
    return dict(title=title, where=where, lines=lines, text="\n".join(["%s" % path] + lines) + "\n")

def cmd_run(args):
    p = load()
    secs = int(args[args.index("--seconds") + 1]) if "--seconds" in args else 45
    extra = dict(a.split("=", 1) for a in args if re.match(r"^[A-Z][A-Z0-9_]*=", a))
    run_dir = os.path.join(LOGDIR, "test", now())
    n = 1
    while os.path.exists(run_dir):
        n += 1; run_dir = os.path.join(LOGDIR, "test", "%s-%d" % (now(), n))
    app = app_path(p)
    env = {}
    if p["target"] == "win64":
        binary = os.path.join(app, "Contents", "MacOS", p["appName"])
        env[p.get("envPrefix", "GAME") + "_GAME_DIR"] = p["gameFolder"]
        shot = os.path.join(run_dir, "frame.ppm")
        env.update({"RT_GL_SCREENSHOT": "300", "RT_GL_SCREENSHOT_FILE": shot} if p.get("openGL") else {"RT_SCREENSHOT": "300", "RT_SCREENSHOT_FILE": shot})
        cmd = [binary, os.path.join(p["gameFolder"], p["exe"]), p["gameFolder"]]
    else:
        binary = os.path.join(SRC, "build", p["appName"])
        res = os.path.join(p["appBundle"], "Contents", "Resources") if p.get("appBundle") else p["gameFolder"]
        env.update(RT32_SHOT="300", RT32_SHOT_DIR=run_dir)
        cmd = [binary, "orig.bin", res]
    env.update(extra)
    if not os.path.exists(binary):
        say("✗ Il gioco non è compilato: prima la build"); return 2
    os.makedirs(run_dir, exist_ok=True)
    logf = os.path.join(os.path.expanduser("~/Library/Logs"), p.get("logName", "") + ".log")
    pos = os.path.getsize(logf) if os.path.exists(logf) else 0
    say("▶︎ Avvio del gioco per %d secondi" % secs)
    def tick(t): progress(min(1, t / secs), "Prova del gioco (%d/%d s)" % (min(t, secs), secs))
    t0 = time.time()
    sample = os.path.join(run_dir, "sample.txt")
    def snapshot(pid):   # still running at the end: where is it? (only when it drew nothing, the interesting case)
        if not [f for f in os.listdir(run_dir) if f.startswith(("frame", "shot_"))] and shutil.which("sample"):
            subprocess.run(["sample", str(pid), "3", "-mayDie", "-file", sample], capture_output=True, timeout=60)
    st, text, timed_out = stream(cmd, os.path.join(run_dir, "run.log"), env=env, timeout=secs, on_tick=tick, before_kill=snapshot)
    elapsed = time.time() - t0
    if os.path.exists(logf) and os.path.getsize(logf) > pos:
        with open(logf, errors="replace") as f:
            f.seek(pos); more = f.read()
        if more.strip() and more.strip() not in text:
            text += "\n" + more
            write(os.path.join(run_dir, "game.log"), more)
    errs = rs_errors.parse_run(text)
    report = crash_report(os.path.basename(binary), t0)
    if report:
        write(os.path.join(run_dir, "crash_report.txt"), report["text"])
        if not any(e["severity"] == "blocker" for e in errs):
            errs.append(rs_errors.E("blocker", "crash", report["title"], where=report["where"],
                                    hint="Dal crash report di macOS (Log/test/<ora>/crash_report.txt). Se in cima allo stack c'è il runtime "
                                         "(rt_*, I_*), il bug è in una funzione Windows del framework; se c'è dyld, manca una libreria.",
                                    raw=report["lines"]))
    if st not in (0, None) and not timed_out and not any(e["severity"] in ("blocker", "error") for e in errs):
        sig = -st if isinstance(st, int) and st < 0 else None
        tail = [l for l in text.strip().splitlines()[-12:]]
        errs.append(rs_errors.E("blocker", "uscita anomala",
                                "Il gioco si è chiuso subito %s senza messaggi del runtime" % ("(segnale %d)" % sig if sig else "(codice %s)" % st),
                                hint="Nessuna riga [rt] nel log: il processo è finito prima del runtime o per un motivo esterno. "
                                     "Prova `./rs run --seconds 20 RT_STRICT=1` e guarda Log/test/<ora>/run.log; se manca una libreria lo dice dyld.",
                                raw=tail or ["(log vuoto)"]))
    frames = [f for f in os.listdir(run_dir) if f.startswith(("frame", "shot_"))]
    if timed_out and not frames and os.path.exists(sample):
        top = sample_top(sample)
        errs.append(rs_errors.E("error", "nessun frame", "In esecuzione dopo %d s ma non ha disegnato nulla" % secs,
                                hint="Il gioco gira ma non arriva a disegnare: aspetta qualcosa (un file di dati, una finestra di dialogo, "
                                     "un thread), oppure disegna con un'API che il runtime non mostra. Qui sotto le funzioni dove passava più "
                                     "tempo (stack campionato con sample: Log/test/<ora>/sample.txt).",
                                raw=top or ["(nessun campione)"]))
    crashed = any(e["category"] == "crash" for e in errs) or (st not in (0, None) and not timed_out)
    if timed_out and not crashed: outcome = "ancora in esecuzione dopo %d s" % secs
    elif crashed: outcome = "crash dopo %.0f s" % elapsed
    else: outcome = "chiuso da solo dopo %.0f s (codice %s)" % (elapsed, st)
    blockers = [e for e in errs if e["severity"] in ("blocker", "error")]
    prev = history()
    result = dict(time=os.path.basename(run_dir), seconds=round(elapsed, 1), status=st, timed_out=timed_out, crashed=crashed,
                  frame_captured=bool(frames), outcome=outcome, errors=len(errs), blockers=len(blockers),
                  missing=len([e for e in errs if e["category"] == "funzione mancante"]))
    note = ""
    if prev:
        try:
            with open(os.path.join(LOGDIR, "test", prev[-1]["time"], "errors.json")) as f: old = {e["key"] for e in json.load(f)}
            new = {e["key"] for e in errs}
            result["fixed"], result["new"] = len(old - new), len(new - old)
            note = "Rispetto al test precedente: %d %s, %d %s." % (result["fixed"], "risolto" if result["fixed"] == 1 else "risolti",
                                                                   result["new"], "nuovo" if result["new"] == 1 else "nuovi")
        except OSError:
            pass
    write_json(os.path.join(run_dir, "result.json"), result)
    write_json(os.path.join(run_dir, "errors.json"), errs)
    write_json(os.path.join(ERRDIR, "test.json"), dict(status=1 if crashed else 0, time=result["time"],
               note="Esito: %s. %s%s" % (outcome, "Il gioco ha disegnato almeno 300 frame. " if frames else "", note), errors=errs))
    progress(1, "Prova finita: " + outcome)
    say("Esito: " + outcome + ("  ·  300 frame disegnati" if frames else ""))
    if note: say(note)
    summary("Prova", errs, ok=not crashed and not blockers)
    package(p)
    return 0 if not crashed and not blockers else 1

def cmd_test(args):
    if cmd_build([a for a in args if a == "--clean"]) != 0: return 1
    return cmd_run(args)

def summary(what, errs, ok):
    c = {s: len([e for e in errs if e["severity"] == s]) for s in ("blocker", "error", "warning")}
    say("%s %s: %d bloccanti, %d errori, %d avvisi  →  Errori/ERRORI.md" % ("✓" if ok else "✗", what, c["blocker"], c["error"], c["warning"]))
    for e in [e for e in errs if e["severity"] in ("blocker", "error")][:8]:
        say("   · [%s] %s%s" % (e["category"], e["title"], ("  (" + e["where"] + ")") if e["where"] else ""))

# ----------------------------------------------------------------------------------------------------------------
# the package for Claude Code: everything it needs, in the game folder

def load_json(path):
    try:
        with open(path) as f: return json.load(f)
    except (OSError, ValueError):
        return None

def package(p=None):
    p = p or load()
    fw = framework()
    win = p["target"] == "win64"
    for d in (REPORT, ERRDIR, LOGDIR, CLDIR): os.makedirs(d, exist_ok=True)
    link = os.path.join(ROOT, "Framework")
    if not os.path.lexists(link):
        try: os.symlink(fw, link)
        except OSError: pass
    build = load_json(os.path.join(ERRDIR, "build.json"))
    test = load_json(os.path.join(ERRDIR, "test.json"))
    analysis = load_json(os.path.join(REPORT, "analisi.json"))
    h = history()

    # Errori/ERRORI.md
    parts = []
    if build: parts.append(rs_errors.errors_md("Errori di build", build["errors"], "Build %s: %s." % (build["time"], "riuscita" if build["status"] == 0 else "NON riuscita")))
    if test: parts.append(rs_errors.errors_md("Errori nella prova del gioco", test["errors"], test.get("note", "")))
    write(os.path.join(ERRDIR, "ERRORI.md"), "\n".join(parts) or "# Errori\n\nNessuna build ancora.\n")

    # Claude/STORICO.md
    L = ["# Storico delle prove", "", "| quando | esito | 300 frame | bloccanti | funzioni mancanti | risolti | nuovi |", "|---|---|---|---|---|---|---|"]
    for r in reversed(h):
        L.append("| %s | %s | %s | %d | %d | %s | %s |" % (r["time"], r["outcome"], "sì" if r["frame_captured"] else "no", r["blockers"], r["missing"],
                                                          r.get("fixed", "—"), r.get("new", "—")))
    write(os.path.join(CLDIR, "STORICO.md"), "\n".join(L) + "\n")
    notes = os.path.join(CLDIR, "NOTE.md")
    if not os.path.exists(notes):
        write(notes, "# Note di lavoro\n\nClaude Code annota qui, a ogni sessione, cosa ha provato, cosa ha funzionato e cosa resta da fare.\n")

    # state, in words
    built_ok = build is not None and build["status"] == 0
    last = h[-1] if h else None
    if build is None: state, goal = "Il gioco non è ancora stato compilato.", "compilare il gioco e farlo arrivare al primo frame"
    elif not built_ok: state, goal = "L'ultima build NON è riuscita.", "far riuscire la build, poi far arrivare il gioco al primo frame"
    elif last is None: state, goal = "La build è riuscita; il gioco non è ancora stato provato.", "provare il gioco (`./rs run`) e sistemare cosa lo blocca"
    elif last["crashed"]: state, goal = "Il gioco va in crash (%s)." % last["outcome"], "eliminare il crash e arrivare al primo frame"
    elif not last["frame_captured"]: state, goal = "Il gioco non va in crash ma non arriva a disegnare 300 frame (%s)." % last["outcome"], "far arrivare il gioco a disegnare"
    else: state, goal = "Il gioco parte e disegna (%s)." % last["outcome"], "sistemare i problemi rimasti (funzioni mancanti, grafica, audio, input) e ottimizzare le prestazioni"
    top = [e for e in ((build or {}).get("errors", []) if not built_ok else (test or {}).get("errors", [])) if e["severity"] in ("blocker", "error", "warning")][:12]
    top_md = "\n".join("- **%s** · %s: `%s`%s" % (e["severity"], e["category"], e["title"], (" — " + e["where"]) if e["where"] else "") for e in top) or "- nessuno"
    verdict = "%s (%d/100)" % (analysis["verdict"], analysis["score"]) if analysis else "non calcolata"
    mods = p.get("modules") or []
    mods_md = ("\n- The game's own DLLs are translated with it as modules (Makefile `MODULE_RULES`, generated C in `Sorgente/gen_<name>/`, "
               "rebased into the runtime's DLL range): " + ", ".join("`%s` at 0x%s" % (m["dll"], m["rebase"]) for m in mods) +
               ". A DLL loaded at run time with LoadLibrary that is not listed must be added to `modules` in `Sorgente/.recompstudio.json` "
               "(then `./rs regen`).") if mods else ""

    write(os.path.join(CLDIR, "ATTIVITA.md"), f"""# Attività per Claude Code

**Obiettivo:** {goal}.

**Stato:** {state}

Lavora a cicli:
1. Scegli il problema più grave in `Errori/ERRORI.md` (prima i bloccanti, poi gli errori).
2. Trova la causa (leggi il codice di `Framework/`, ma non modificarlo) e correggi nei file del gioco (`Sorgente/`).
3. Correggi con una modifica mirata.
4. Esegui `cd Sorgente && ./rs test` e controlla l'esito e `./rs history`.
5. Annota in `Claude/NOTE.md` cosa hai fatto e cosa hai visto.

Fermati quando l'obiettivo è raggiunto o quando serve una mia decisione, e riassumimi in italiano: cosa hai cambiato,
l'esito dell'ultima prova, i prossimi passi.
""")

    write(os.path.join(ROOT, "CLAUDE.md"), f"""# {p['name']} → Apple Silicon (Recomp-Framework)

This folder is a port of **{p['name']}** made with Recomp Studio. The game's {'Windows x86-64 executable' if win else '32-bit Intel Mac executable'}
is statically translated to C, compiled for arm64 and linked with a native runtime that implements the original platform
on macOS. **Talk to the user in Italian.** Start by reading `Claude/ATTIVITA.md` (the task) and `Claude/NOTE.md` (your notes so far).

## Current state
- {state}
- Feasibility: {verdict} (`Report/fattibilita.md`){mods_md}
- Most important problems now (full list with explanations in `Errori/ERRORI.md`, raw data in `Errori/*.json`):
{top_md}

## Folder
| Path | |
|---|---|
| `{p['appName']}.app` | the built game |
| `Sorgente/` | the project: `Makefile`, `{'game.c' if win else 'game32.c'}`, {'`native.txt`, `patches.txt`' if win else '`hle.txt`'}, `gen/` (generated C, never edit by hand), `build/` |
| `Framework/` | Recomp-Framework (link to `{fw}`): translator and runtime, **identical to the original on GitHub, read only**. Its `README.md` documents every option and diagnostic switch |
| `Errori/` | readable errors of the last build and test |
| `Log/` | `build.log`, `test/<time>/run.log` (+ `frame.ppm` / `shot_300.png` when the game drew 300 frames) |
| `Report/` | feasibility analysis |
| `Claude/` | `ATTIVITA.md` task, `NOTE.md` your notes (keep it updated), `STORICO.md` test history |

The user's game copy is `{p['gameFolder']}`: **read only**, never modify it or copy it here.

## Build and test (always through ./rs, from Sorgente/)
- `./rs test` — translate if needed, compile, put the app here, run the game for 45 s, collect errors. Exit 0 = no crash and no blocking error.
- `./rs build`, `./rs run --seconds 90 [VAR=value ...]` — the two halves; runtime switches as `VAR=value` (e.g. `RT_WATCHDOG=10`{', `RT_STRICT=1`' if win else ', `RT32_STRICT=1`'}).
- `./rs errors`, `./rs history`.
- Never run `make clean` (it deletes the Vulkan driver, which takes up to an hour to build). `./rs build --clean` keeps it.

## Where fixes go
**Recomp-Framework (`Framework/`) is never modified**: it must stay identical to the original on GitHub. Read it to
understand a problem; every fix goes in this game's `Sorgente/`.
{"- **Missing Windows function** (`[rt] unimplemented import dll!Name`): implement `void I_<dll>_dll_<Name>(CPU *c)` in `Sorgente/fix.c` (yours: Recomp Studio never rewrites it). Arguments `A0..A3` (rcx, rdx, r8, r9), `AN(n)` for n ≥ 4, floats `AF(n)`/`AD(n)`; return with `RET(v)`; guest pointers are host pointers (`PTR(a)`). Copy the style of the neighbouring implementations in `Framework/runtime/` and follow the Win32 documentation. Only functions the runtime does not have: defining one it has is a duplicate symbol." if win else "- **Missing system function** (`[rt] unimplemented import _name`): the 32-bit Mac runtime is in `Framework/mac32/runtime/` (read only): implement it in `Sorgente/game32.c` as an HLE hook (`hle.txt`)."}
{"- **C runtime of MinGW builds, imports by ordinal**: `Sorgente/compat.c` is generated from the game's imports at every build: never edit it; its last line lists what is still missing. A function you write in `fix.c` replaces the generated one." + chr(10) + "- **Imported variables** (`msvcrt.dll!_fmode (variabile importata)` in compat.c's last line, data-only DLLs): the framework does not bind them. Define the variable in `fix.c` and, in `patches.txt`, replace the instruction that loads its import slot (`mov reg, [rip+…]` on the `__imp_` address) with `C.<reg> = (uint64_t)&your_variable;`." + chr(10) if win else ""}{"- **Game-specific**: `Sorgente/game.c` (the settings block between the Recomp Studio markers is rewritten by the app: put code after it), `native.txt` (`address name`: replace a guest function with a native one, defined in `fix.c`), `patches.txt` (`address code`: replace one instruction with C, registers as `C.<reg>`). Editing them re-translates automatically." if win else "- **Engine hooks**: `Sorgente/game32.c` (`game32_start`, `game32_frame`, input; call engine symbols with `guest_func(\"_Sym\")` and `guest_call`). Engine functions that talked to the old OS: list them in `hle.txt` (`address name`) and define `H_<name>(CPU *c)`. Likely entry points are in `Report/fattibilita.md`; `nm -arch i386 Sorgente/orig.bin` lists all symbols."}
- **Translator** (`unsupported instruction`, `call to untranslated code`, a compile error inside `gen/`): work around it in the game: `patches.txt` for one instruction, `native.txt` + `fix.c` for a whole function. When only a change to the framework can fix it, do not make it: describe it in `Claude/PROPOSTE_FRAMEWORK.md` (problem, evidence from the logs, the change you would make) and tell the user.
- **Crash** (`[rt] signal …`): `native pc in …` = bug in the runtime; otherwise in translated code at the guest function shown; the stack lists guest return addresses. `RT_WATCHDOG=10` for hangs; probes and watchpoints in the framework README ("Diagnostics").
- **Performance** (once it runs): framework README, "Profile-guided optimization", `-DRT_RELAX_FP`, native replacements of hot functions.

## Rules
- One focused change at a time, then `./rs test`. A green build is not enough: check the test outcome.
- Never modify `Framework/` (not even on a branch): proposals go in `Claude/PROPOSTE_FRAMEWORK.md`. Commit the game's changes in this folder's git repository. Never force-push or rewrite history.
- Never touch the user's game files, never disable checks to hide errors.
- Update `Claude/NOTE.md` at every cycle.
""")

    write(os.path.join(ROOT, "LEGGIMI.md"), f"""# {p['name']}

- **{p['appName']}.app** — il gioco per Mac. Aprilo per giocare (trova da solo la tua copia del gioco).
- **Errori/ERRORI.md** — cosa non va, spiegato.
- **Report/fattibilita.md** — quanto è difficile questo porting e perché.
- **Log/** — i log completi di build e prove.
- **Claude/** — attività, note e storico per Claude Code.
- **Sorgente/** — il codice del port: lo modifica Claude Code (le sue correzioni sono in `fix.c`, `patches.txt`, `native.txt`).
- **Framework/** — Recomp-Framework, identico all'originale: non viene mai modificato.

## Sistemare i bug con Claude Code
1. Apri Claude Code (app desktop) e scegli questa cartella come cartella di lavoro.
2. Scrivi: «Leggi Claude/ATTIVITA.md e inizia.»
3. Quando ha finito, torna in Recomp Studio e premi **Ricompila** (o lascia che Claude esegua `./rs test`).
""")

    settings = os.path.join(ROOT, ".claude", "settings.json")
    absp = lambda d: "//" + os.path.realpath(d).lstrip("/")   # Claude Code permission rules: //path is an absolute path
    write_json(settings, {"permissions": {
        "additionalDirectories": [fw],
        "allow": ["Bash(./rs:*)", "Bash(cd Sorgente && ./rs:*)", "Bash(make gen:*)", "Bash(make app:*)", "Bash(make -j*)",
                  "Bash(nm:*)", "Bash(otool:*)", "Bash(git status:*)", "Bash(git diff:*)", "Bash(git log:*)", "Bash(git add:*)",
                  "Bash(git commit:*)", "Read(%s/**)" % absp(fw)],
        # Recomp-Framework stays identical to the original: Claude reads it but never edits it
        "deny": ["Bash(make clean:*)", "Edit(%s/**)" % absp(p["gameFolder"]), "Edit(%s/**)" % absp(fw), "Write(%s/**)" % absp(fw),
                 "Edit(Framework/**)", "Write(Framework/**)", "Bash(git push --force:*)"]}})
    return 0

def cmd_package(args): return package()

def cmd_errors(args):
    fp = os.path.join(ERRDIR, "ERRORI.md")
    print(open(fp).read() if os.path.exists(fp) else "Nessun errore registrato.")
    return 0

def cmd_history(args):
    for r in history():
        say("%s  %-36s  bloccanti %d  mancanti %d%s" % (r["time"], r["outcome"], r["blockers"], r["missing"],
                                                       ("  (+%d risolti, %d nuovi)" % (r["fixed"], r["new"])) if "fixed" in r else ""))
    return 0

def cmd_analyze(args):
    p = load()
    progress(-1, "Analisi")
    r = rs_analyze.analyze(p["sourcePath"], framework(), "--deep" in args, binary=p["sourcePath"])
    write_json(os.path.join(REPORT, "analisi.json"), r)
    write(os.path.join(REPORT, "fattibilita.md"), rs_analyze.markdown(r))
    say("Verdetto: %s (%d/100) → Report/fattibilita.md" % (r["verdict"], r["score"]))
    package(p)
    return 0

def cmd_regen(args):
    msg = rs_project.regen(SRC, framework())
    if msg: say("✗ " + msg); return 1
    say("Makefile e %s aggiornati" % rs_project.source_file(load()))
    return 0

def cmd_new(args):
    if not args: say(__doc__); return 2
    def opt(flag, default=None):
        return args[args.index(flag) + 1] if flag in args and args.index(flag) + 1 < len(args) else default
    path = os.path.abspath(args[0])
    ws = os.path.abspath(opt("--workspace", workspace()))
    fw = os.path.join(ws, "Recomp-Framework")
    progress(-1, "Creazione del progetto")
    try:
        folder, a = rs_project.new(path, ws, fw, name=opt("--name"), analysis_dir=opt("--analysis"))
    except rs_project.Exists as e:
        say("Gioco già presente: report aggiornato in %s" % e.folder)
        print("@@project " + e.folder, flush=True)
        return 0
    except RuntimeError as e:
        say("✗ " + str(e)); return 1
    set_source(os.path.join(folder, "Sorgente"))
    p = load()
    package(p)
    subprocess.run("git init -q && git add -A && git -c user.name='Recomp Studio' -c user.email='recompstudio@localhost' "
                   "commit -qm 'Gioco aggiunto con Recomp Studio'", shell=True, cwd=folder)
    say("Progetto creato: %s" % folder)
    say("  gioco: %s (%s) · %s %d/100" % (p["name"], p["target"], a["verdict"], a["score"]))
    for m in p.get("modules") or []: say("  DLL da tradurre: %s → 0x%s" % (m["dll"], m["rebase"]))
    print("@@project " + folder, flush=True)
    return 0

def cmd_status(args):
    p = load()
    say("%s (%s)" % (p["name"], p["target"]))
    say("  tradotto: %s" % ("sì" if os.path.exists(os.path.join(SRC, "gen", "tables.c")) else "no"))
    say("  app:      %s" % ("sì" if os.path.isdir(app_path(p)) else "no"))
    h = history()
    if h: say("  ultima prova: %s — %s" % (h[-1]["time"], h[-1]["outcome"]))
    return 0

COMMANDS = dict(build=cmd_build, run=cmd_run, test=cmd_test, errors=cmd_errors, history=cmd_history, analyze=cmd_analyze,
                package=cmd_package, handoff=cmd_package, status=cmd_status, regen=cmd_regen, new=cmd_new)

def main():
    a = sys.argv[1:]
    if not a or a[0] not in COMMANDS:
        print(__doc__); return 2
    return COMMANDS[a[0]](a[1:])

if __name__ == "__main__":
    sys.exit(main() or 0)
