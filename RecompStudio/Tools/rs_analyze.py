#!/usr/bin/env python3
"""Recomp Studio: feasibility analysis of a game for Recomp-Framework.

usage: rs_analyze.py PATH --framework FW [--json OUT] [--md OUT] [--deep] [--binary EXE]
  PATH       a game executable (.exe / Mach-O), a .app bundle or a game folder
  --binary   analyse this executable (one of the candidates found in PATH)
  --deep     also disassemble the code (capstone) looking for instructions the translator does not support

Prints the report as JSON on stdout when --json is not given. Standard library only (capstone optional).
"""
import glob, json, math, os, re, shutil, struct, subprocess, sys, time

# ----------------------------------------------------------------------------------------------------------------
# PE

class PE:
    def __init__(self, path):
        self.path = path
        with open(path, "rb") as f:
            self.data = f.read()
        d = self.data
        if d[:2] != b"MZ": raise ValueError("not a PE")
        o = struct.unpack_from("<I", d, 0x3C)[0]
        if d[o:o + 4] != b"PE\0\0": raise ValueError("not a PE")
        self.machine, nsec, _, _, _, optsize, self.characteristics = struct.unpack_from("<HHIIIHH", d, o + 4)
        opt = o + 24
        self.magic = struct.unpack_from("<H", d, opt)[0]
        self.is64 = self.magic == 0x20B
        if self.is64:
            self.entry = struct.unpack_from("<I", d, opt + 16)[0]
            self.base = struct.unpack_from("<Q", d, opt + 24)[0]
            ndir_off = opt + 108
        else:
            self.entry = struct.unpack_from("<I", d, opt + 16)[0]
            self.base = struct.unpack_from("<I", d, opt + 28)[0]
            ndir_off = opt + 92
        ndir = struct.unpack_from("<I", d, ndir_off)[0]
        self.dirs = [struct.unpack_from("<II", d, ndir_off + 4 + 8 * i) for i in range(min(ndir, 16))]
        self.sections = []
        so = opt + optsize
        for i in range(nsec):
            name, vsize, va, rsize, rptr = struct.unpack_from("<8sIIII", d, so + 40 * i)
            chars = struct.unpack_from("<I", d, so + 40 * i + 36)[0]
            self.sections.append(dict(name=name.rstrip(b"\0").decode("latin-1"), vsize=vsize, va=va, rsize=rsize,
                                      rptr=rptr, chars=chars))
        self.imports = self._imports()
        self.delay_imports = self._delay_imports()

    def off(self, rva):
        for s in self.sections:
            if s["va"] <= rva < s["va"] + max(s["vsize"], s["rsize"]):
                o = rva - s["va"] + s["rptr"]
                return o if o < len(self.data) else None
        return rva if rva < 0x1000 else None

    def cstr(self, rva, limit=512):
        o = self.off(rva)
        if o is None: return ""
        e = self.data.find(b"\0", o, o + limit)
        return self.data[o:e if e >= 0 else o + limit].decode("latin-1")

    def _thunks(self, rva):
        names, o = [], self.off(rva)
        if o is None: return names
        size = 8 if self.is64 else 4
        flag = 1 << (63 if self.is64 else 31)
        while o + size <= len(self.data) and len(names) < 20000:
            v = struct.unpack_from("<Q" if self.is64 else "<I", self.data, o)[0]
            if not v: break
            names.append("#%d" % (v & 0xFFFF) if v & flag else self.cstr((v & 0x7FFFFFFF) + 2))
            o += size
        return names

    def _imports(self):
        out = {}
        if len(self.dirs) < 2 or not self.dirs[1][0]: return out
        o = self.off(self.dirs[1][0])
        while o is not None and o + 20 <= len(self.data):
            oft, _, _, name, ft = struct.unpack_from("<IIIII", self.data, o)
            if not (oft or name or ft): break
            dll = self.cstr(name).lower()
            out.setdefault(dll, []).extend(self._thunks(oft or ft))
            o += 20
        return out

    def _delay_imports(self):
        out = {}
        if len(self.dirs) < 14 or not self.dirs[13][0]: return out
        o = self.off(self.dirs[13][0])
        while o is not None and o + 32 <= len(self.data):
            attrs, name, _, _, int_rva = struct.unpack_from("<IIIII", self.data, o)
            if not name: break
            dll = self.cstr(name).lower()
            out.setdefault(dll, []).extend(self._thunks(int_rva))
            o += 32
        return out

    def exports(self):
        """Exported names -> RVA."""
        out = {}
        if not self.dirs or not self.dirs[0][0]: return out
        o = self.off(self.dirs[0][0])
        if o is None or o + 40 > len(self.data): return out
        nfun, nnames, afun, anames, aords = struct.unpack_from("<IIIII", self.data, o + 20)
        fo, no, oo = self.off(afun), self.off(anames), self.off(aords)
        if None in (fo, no, oo): return out
        for i in range(min(nnames, 100000)):
            nm = self.cstr(struct.unpack_from("<I", self.data, no + 4 * i)[0])
            k = struct.unpack_from("<H", self.data, oo + 2 * i)[0]
            if k < nfun: out[nm] = struct.unpack_from("<I", self.data, fo + 4 * k)[0]
        return out

    def section_bytes(self, s):
        return self.data[s["rptr"]:s["rptr"] + min(s["rsize"], s["vsize"] or s["rsize"])]

    def pdata(self):
        """(begin, end) RVAs of the functions in the exception directory."""
        if len(self.dirs) < 4 or not self.dirs[3][0]: return []
        o, n = self.off(self.dirs[3][0]), self.dirs[3][1] // 12
        if o is None: return []
        return [struct.unpack_from("<II", self.data, o + 12 * i)[:2] for i in range(n) if o + 12 * i + 8 <= len(self.data)]

    @property
    def clr(self):
        return len(self.dirs) > 14 and self.dirs[14][0] != 0


def entropy(b):
    if not b: return 0.0
    counts = [0] * 256
    step = max(1, len(b) // 2_000_000)   # sample big sections
    n = 0
    for x in b[::step]:
        counts[x] += 1; n += 1
    return -sum(c / n * math.log2(c / n) for c in counts if c)

# ----------------------------------------------------------------------------------------------------------------
# Mach-O (i386)

class MachO:
    def __init__(self, path):
        self.path = path
        with open(path, "rb") as f:
            data = f.read()
        self.fat = False
        off = 0
        if struct.unpack_from(">I", data, 0)[0] == 0xCAFEBABE:
            self.fat = True
            n = struct.unpack_from(">I", data, 4)[0]
            self.archs = []
            for i in range(n):
                cpu, _, o, size, _ = struct.unpack_from(">IIIII", data, 8 + 20 * i)
                self.archs.append(cpu)
                if cpu == 7: off = o
            if 7 not in self.archs: raise ValueError("no i386 slice")
        self.data = data[off:]
        d = self.data
        magic, self.cpu, _, self.filetype, ncmds, sizeofcmds, _ = struct.unpack_from("<IIIIIII", d, 0)
        if magic != 0xFEEDFACE or self.cpu != 7: raise ValueError("not an i386 Mach-O")
        self.dylibs, self.sections, self.symbols = [], [], []
        o = 28
        symtab = None
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", d, o)
            if cmd == 1:   # LC_SEGMENT
                nsects = struct.unpack_from("<I", d, o + 48)[0]
                for s in range(nsects):
                    so = o + 56 + 68 * s
                    sect = d[so:so + 16].rstrip(b"\0").decode("latin-1")
                    seg = d[so + 16:so + 32].rstrip(b"\0").decode("latin-1")
                    addr, sz = struct.unpack_from("<II", d, so + 32)
                    self.sections.append((seg, sect, addr, sz))
            elif cmd in (0xC, 0x80000018, 0x1F):   # LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB
                name_off = struct.unpack_from("<I", d, o + 8)[0]
                e = d.find(b"\0", o + name_off)
                self.dylibs.append(d[o + name_off:e].decode("latin-1"))
            elif cmd == 2:   # LC_SYMTAB
                symtab = struct.unpack_from("<IIII", d, o + 8)
            o += size
        self.text = next(((a, a + s) for g, n, a, s in self.sections if g == "__TEXT" and n == "__text"), (0, 0))
        self.undefined, self.functions = [], []
        if symtab:
            symoff, nsyms, stroff, strsize = symtab
            for i in range(nsyms):
                strx, ntype, nsect, _, value = struct.unpack_from("<IBBhI", d, symoff + 12 * i)
                if ntype & 0xE0: continue   # stabs
                e = d.find(b"\0", stroff + strx)
                name = d[stroff + strx:e].decode("latin-1")
                if ntype & 0x0E == 0 and ntype & 1 and name: self.undefined.append(name)
                elif ntype & 0x0E == 0x0E and self.text[0] <= value < self.text[1] and name: self.functions.append((value, name))

# ----------------------------------------------------------------------------------------------------------------
# What the framework's runtime implements: every `void I_<name>(CPU *c)`, also through #define macros.

def cname(s):
    return re.sub(r"[^A-Za-z0-9_]", "_", s)

MACRO_DEF = re.compile(r"^[ \t]*#[ \t]*define[ \t]+(\w+)\(([^)]*)\)[ \t]*(.*?)$", re.M)

def _expand(text, macros, depth=0):
    """Expand the function-like macros in text (a small C preprocessor: enough for the runtime's I_ definitions)."""
    if depth > 6: return text
    names = [n for n in macros if n + "(" in text or n + " (" in text]
    if not names: return text
    pat = re.compile(r"\b(%s)\s*\(((?:[^()]|\([^()]*\))*)\)" % "|".join(map(re.escape, names)))
    def sub(m):
        params, body = macros[m.group(1)]
        args = [x.strip() for x in m.group(2).split(",")] if m.group(2).strip() else []
        if len(args) != len(params): return m.group(0)
        out = body
        for p, x in zip(params, args):
            out = re.sub(r"(?<![\w])" + re.escape(p) + r"(?![\w])", lambda _: x, out)
        out = re.sub(r"\s*##\s*", "", out)
        return out
    new = pat.sub(sub, text)
    return new if new == text else _expand(new, macros, depth + 1)

def implemented(runtime_dirs, object_globs=()):
    """Names of the I_<dll>_dll_<name> functions the runtime defines, from its sources (macros expanded)."""
    defs = set()
    files = []
    for rd in runtime_dirs:
        for ext in ("*.c", "*.m", "*.cpp", "*.h"):
            files += glob.glob(os.path.join(rd, ext))
    for f in files:
        try: s = open(f, errors="ignore").read()
        except OSError: continue
        s = re.sub(r"\\\n", " ", s)   # line continuations
        for m in re.finditer(r"\bvoid\s+(I_\w+)\s*\(\s*CPU", s): defs.add(m.group(1))
        macros = {m.group(1): ([p.strip() for p in m.group(2).split(",") if p.strip()], m.group(3)) for m in MACRO_DEF.finditer(s)}
        if not macros: continue
        # macros that end up defining an I_ function
        producing = {n for n, (ps, body) in macros.items() if "I_" in _expand(body, macros) or "void" in body}
        if not producing: continue
        callre = re.compile(r"\b(%s)\s*\(" % "|".join(map(re.escape, producing)))
        for line in s.splitlines():
            if line.lstrip().startswith("#") or not callre.search(line): continue
            for m in re.finditer(r"\bvoid\s+(I_\w+)\s*\(\s*CPU", _expand(line, macros)): defs.add(m.group(1))
    # objects of an earlier build are exact
    for g in object_globs:
        objs = glob.glob(g)
        if not objs: continue
        try:
            out = subprocess.run(["nm", "-gU"] + objs, capture_output=True, text=True, timeout=60).stdout
            for line in out.splitlines():
                p = line.split()
                if len(p) == 3 and p[2].startswith("_I_"): defs.add(p[2][1:])
        except Exception:
            pass
    return defs

# ----------------------------------------------------------------------------------------------------------------
# Finding the game's executable in a folder

SKIP = re.compile(r"(unins|setup|install|redist|vcredist|vc_redist|dxsetup|directx|crash|report|launcher|updater|"
                  r"easyanticheat|battleye|beservice|eac|ue4prereq|prereq|dotnet|physx|cefprocess|helper|benchmark|"
                  r"server|editor|touchup|activation|uplay|origin|steamerr)", re.I)

def kind_of(path):
    try:
        with open(path, "rb") as f: h = f.read(4096)
    except OSError:
        return "unreadable"
    if h[:2] == b"MZ" and len(h) > 0x40:
        o = struct.unpack_from("<I", h, 0x3C)[0]
        if o + 6 <= len(h) and h[o:o + 4] == b"PE\0\0":
            m = struct.unpack_from("<H", h, o + 4)[0]
            return {0x8664: "win64", 0x14C: "win32", 0xAA64: "winarm64"}.get(m, "win-other")
        return "dos"
    if len(h) >= 8:
        be, le = struct.unpack_from(">I", h)[0], struct.unpack_from("<I", h)[0]
        if be == 0xCAFEBABE:
            n = struct.unpack_from(">I", h, 4)[0]
            cpus = [struct.unpack_from(">I", h, 8 + 20 * i)[0] for i in range(min(n, 8)) if 8 + 20 * i + 4 <= len(h)]
            return "mac32" if 7 in cpus else "mac-other"
        if le == 0xFEEDFACE: return "mac32" if struct.unpack_from("<I", h, 4)[0] == 7 else "mac-other"
        if le == 0xFEEDFACF: return "mac64"
    return "other"

def app_executable(app):
    import plistlib
    try:
        with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f: info = plistlib.load(f)
        name = info.get("CFBundleExecutable")
    except Exception:
        name = None
    name = name or os.path.splitext(os.path.basename(app.rstrip("/")))[0]
    p = os.path.join(app, "Contents", "MacOS", name)
    return p if os.path.exists(p) else None

INSTALLER_MARKS = ((b"Nullsoft.NSIS", "NSIS"), (b"NullsoftInst", "NSIS"), (b"Inno Setup", "Inno Setup"),
                   (b"InstallShield", "InstallShield"), (b"7zS.sfx", "7-Zip SFX"), (b";!@Install@!UTF-8!", "7-Zip SFX"))

def installer_type(path):
    """'NSIS', 'Inno Setup', ... when PATH is a setup program rather than the game; else None."""
    if path.lower().endswith(".msi"): return "MSI"
    try:
        with open(path, "rb") as f:
            head = f.read(1 << 20)
            f.seek(max(0, os.path.getsize(path) - (4 << 20))); tail = f.read()
    except OSError: return None
    if head[:2] != b"MZ": return None
    for mark, kind in INSTALLER_MARKS:
        if mark in head or mark in tail: return kind
    return None


def extractors():
    def which(n):
        for d in ("/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"):
            if os.path.exists(os.path.join(d, n)): return os.path.join(d, n)
        return shutil.which(n)
    return which("7zz") or which("7z"), which("innoextract")


def extract_installer(path, dest_root):
    """Unpack a setup program into DEST_ROOT/<name> without running it. Returns (folder, None) or (None, message)."""
    kind = installer_type(path)
    seven, inno = extractors()
    name = re.sub(r"[^A-Za-z0-9 ._-]", "", os.path.splitext(os.path.basename(path))[0]).strip() or "Gioco"
    dest = os.path.join(dest_root, name)
    if os.path.isdir(dest) and any(f.lower().endswith(".exe") for _, _, fs in os.walk(dest) for f in fs):
        return dest, None
    tools = ([("innoextract", [inno, "-s", "-d", dest, path])] if inno and kind == "Inno Setup" else []) + \
            ([("7-Zip", [seven, "x", "-y", "-o" + dest, path])] if seven else []) + \
            ([("innoextract", [inno, "-s", "-d", dest, path])] if inno and kind != "Inno Setup" else [])
    if not tools:
        return None, ("È un programma di installazione (%s). Installa «7-Zip e innoextract» dalla pagina Configurazione: "
                      "Recomp Studio lo aprirà senza eseguirlo. Oppure installa il gioco e trascina la cartella installata." % kind)
    print("@@progress -1.0000 Estrazione dell'installer (%s)" % kind, flush=True)
    os.makedirs(dest, exist_ok=True)
    for label, cmd in tools:
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode == 0 and any(f.lower().endswith(".exe") for _, _, fs in os.walk(dest) for f in fs):
            print("Installer estratto con %s in %s" % (label, dest), flush=True)
            return dest, None
    return None, "Non sono riuscito ad aprire l'installer (%s): installa il gioco e trascina la cartella installata." % kind


def candidates(path):
    """Executables under PATH, best first: [(path, kind, score, reason)]."""
    path = os.path.abspath(path.rstrip("/"))
    if os.path.isfile(path):
        return [(path, kind_of(path), 100, "scelto")]
    if path.endswith(".app"):
        exe = app_executable(path)
        return [(exe, kind_of(exe), 100, "eseguibile dell'app")] if exe else []
    folder = os.path.basename(path).lower()
    found = []
    base_depth = path.count(os.sep)
    for root, dirs, files in os.walk(path):
        if root.count(os.sep) - base_depth >= 5:
            dirs[:] = []; continue
        dirs[:] = [d for d in dirs if not d.startswith(".") and not d.lower().endswith(("_data", ".app"))
                   and d.lower() not in ("redist", "_commonredist", "directx", "vcredist", "support", "__installer")]
        for d in list(os.listdir(root)):
            if d.endswith(".app") and os.path.isdir(os.path.join(root, d)):
                exe = app_executable(os.path.join(root, d))
                if exe: found.append(exe)
        for f in files:
            if f.lower().endswith(".exe"): found.append(os.path.join(root, f))
    out = []
    for p in found:
        k = kind_of(p)
        name = os.path.basename(p).lower()
        score, why = 0, []
        if k == "win64": score += 50; why.append("Windows 64-bit")
        elif k == "mac32": score += 50; why.append("Mac Intel 32-bit")
        elif k == "win32": score += 10; why.append("Windows 32-bit")
        if SKIP.search(name): score -= 40; why.append("sembra uno strumento di supporto")
        if installer_type(p): score -= 60; why.append("programma di installazione")
        stem = re.sub(r"[^a-z0-9]", "", os.path.splitext(name)[0])
        fstem = re.sub(r"[^a-z0-9]", "", folder)
        if stem and fstem and (stem in fstem or fstem in stem): score += 25; why.append("nome simile alla cartella")
        if "shipping" in name or name.endswith("x64.exe") or "win64" in p.lower(): score += 10
        try: size = os.path.getsize(p)
        except OSError: size = 0
        score += min(20, size // (5 << 20))
        out.append((p, k, score, ", ".join(why)))
    out.sort(key=lambda x: -x[2])
    return out

# ----------------------------------------------------------------------------------------------------------------
# The analysis

SYSTEM_DLLS = set("""kernel32 user32 gdi32 advapi32 shell32 ole32 oleaut32 ws2_32 winmm version shlwapi comdlg32 comctl32
setupapi imm32 dbghelp psapi iphlpapi crypt32 bcrypt secur32 winhttp wininet wintrust ntdll rpcrt4 hid dinput8 xinput1_3
xinput1_4 xinput9_1_0 dsound d3d9 d3d11 d3d12 dxgi d3dcompiler_47 d3dcompiler_43 opengl32 glu32 vulkan-1 xaudio2_9
xaudio2_8 x3daudio1_7 mfplat mfreadwrite mf propsys dwmapi uxtheme powrprof normaliz userenv wtsapi32 avrt mmdevapi
ucrtbase vcruntime140 vcruntime140_1 msvcp140 msvcp140_1 msvcp140_2 msvcp140_atomic_wait msvcp140_codecvt_ids concrt140 vcomp140 msvcrt pdh netapi32 winspool
dwrite d2d1 windowscodecs shcore cfgmgr32 ncrypt dnsapi wldap32 mswsock wsock32 xinput9_1_0 mscoree ntdll""".split())

def is_system(dll):
    d = dll.lower().rsplit(".", 1)[0]
    return d in SYSTEM_DLLS or d.startswith("api-ms-win-") or d.startswith("ext-ms-")

# what an import tells about the game
GRAPHICS = [("vulkan-1.dll", "Vulkan"), ("opengl32.dll", "OpenGL"), ("d3d12.dll", "Direct3D 12"), ("d3d11.dll", "Direct3D 11"),
            ("d3d9.dll", "Direct3D 9"), ("dxgi.dll", "DXGI")]

ENGINES = [
    ("UnityPlayer.dll", "Unity"), ("GameAssembly.dll", "Unity (IL2CPP)"), ("mono-2.0-bdwgc.dll", "Unity (Mono)"),
    ("Engine/Binaries", "Unreal Engine"), ("Engine\\Binaries", "Unreal Engine"),
    ("data.win", "GameMaker"), ("*.pck", "Godot"), ("bin/engine.dll", "Source"), ("base/*.resources", "id Tech"),
    ("*.rgss3a", "RPG Maker"), ("nw.dll", "NW.js"), ("libcef.dll", "Chromium (CEF)"), ("*.jar", "Java"),
]

def factor(sev, title, detail, impact=0, fid=None):
    return dict(severity=sev, title=title, detail=detail, impact=impact, id=fid or re.sub(r"\W+", "_", title.lower())[:40])

def folder_has(folder, pattern):
    if not folder: return False
    if any(c in pattern for c in "*?"):
        return bool(glob.glob(os.path.join(folder, pattern))) or bool(glob.glob(os.path.join(folder, "*", pattern)))
    return os.path.exists(os.path.join(folder, pattern.replace("\\", "/")))

def game_root(exe):
    """The game's top folder: the steamapps/common/<name> folder, else the exe's folder (Unreal: 3 levels up)."""
    parts = exe.split(os.sep)
    low = [p.lower() for p in parts]
    for i in range(len(low) - 2):
        if low[i] == "steamapps" and low[i + 1] == "common":
            return os.sep.join(parts[:i + 3])
    d = os.path.dirname(exe)
    if re.search(r"[\\/]Binaries[\\/]Win64$", d):
        return os.path.dirname(os.path.dirname(os.path.dirname(d)))
    return d

def deep_scan(pe, budget=60.0):
    try:
        import capstone
    except ImportError:
        return None
    md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
    md.skipdata = True
    avx, sse42, x87, total = {}, {}, {}, 0
    t0 = time.time()
    funcs = pe.pdata()
    done = 0
    for b, e in funcs:
        if time.time() - t0 > budget: break
        o = pe.off(b)
        if o is None or e <= b: continue
        for ins in md.disasm_lite(pe.data[o:o + (e - b)], pe.base + b):
            m = ins[2]; total += 1
            if m.startswith("v") and m not in ("verr", "verw"): avx[m] = avx.get(m, 0) + 1
            elif m in ("pcmpistri", "pcmpistrm", "pcmpestri", "pcmpestrm"): sse42[m] = sse42.get(m, 0) + 1
            elif m.startswith("f") and m not in ("fxsave", "fxrstor", "fxsave64", "fxrstor64"): x87[m] = x87.get(m, 0) + 1
        done += 1
    return dict(functions_scanned=done, functions_total=len(funcs), instructions=total, partial=done < len(funcs),
                avx=sum(avx.values()), avx_top=sorted(avx.items(), key=lambda x: -x[1])[:8],
                sse42_string=sum(sse42.values()), x87=sum(x87.values()), x87_top=sorted(x87.items(), key=lambda x: -x[1])[:8])

def analyze_win64(exe, fw, deep):
    pe = PE(exe)
    r = dict(kind="win64", kind_label="Windows x86-64")
    root = game_root(exe)
    r["game_folder"] = root
    factors = []
    size_mb = len(pe.data) / 1048576
    funcs = len(pe.pdata())
    r["stats"] = dict(size_mb=round(size_mb, 1), functions=funcs, image_base="0x%x" % pe.base,
                      sections=[dict(name=s["name"], size=s["vsize"], entropy=round(entropy(pe.section_bytes(s)), 2),
                                     code=bool(s["chars"] & 0x20)) for s in pe.sections])

    # architecture / format
    if pe.clr or "mscoree.dll" in pe.imports:
        factors.append(factor("block", "Gioco .NET", "L'eseguibile è codice .NET (CLR): viene compilato al volo e la ricompilazione statica non si applica.", 100))

    # DRM, packers
    names = {s["name"].lower() for s in pe.sections}
    if ".bind" in names:
        factors.append(factor("warn", "DRM Steam (SteamStub)",
                              "L'exe è cifrato dal DRM di Steam (sezione .bind). Serve una copia senza DRM dello stesso exe (ad esempio rimuovendo SteamStub dalla tua copia con Steamless) prima di tradurlo.", 15, "steamstub"))
    packers = [n for n in names if re.match(r"^(upx\d|\.vmp\d|\.themida|\.winlice|\.enigma\d|\.aspack|\.adata|\.petite|\.mpress\d)", n)]
    if packers:
        factors.append(factor("block", "Eseguibile compresso o protetto", "Sezioni " + ", ".join(sorted(packers)) +
                              ": il codice viene decifrato a run time, la traduzione statica non lo vede.", 100, "packer"))
    code_secs = [s for s in r["stats"]["sections"] if s["code"] and s["size"] > 65536]
    if code_secs and all(s["entropy"] > 7.4 for s in code_secs):
        factors.append(factor("block", "Codice cifrato (probabile Denuvo o simili)",
                              "Le sezioni di codice hanno entropia %.2f: sembrano cifrate." % max(s["entropy"] for s in code_secs), 100, "encrypted"))
    if size_mb > 250:
        factors.append(factor("warn", "Eseguibile enorme (%.0f MB)" % size_mb,
                              "Exe così grandi spesso contengono protezioni (Denuvo, VMProtect). Traduzione e compilazione richiederanno molto tempo e memoria.", 10, "huge"))

    # anti-cheat
    for marker, label in (("EasyAntiCheat", "Easy Anti-Cheat"), ("BattlEye", "BattlEye"), ("EAC", None)):
        if label and (folder_has(root, marker) or folder_has(os.path.dirname(exe), marker)):
            factors.append(factor("warn", "Anti-cheat: " + label,
                                  "Il multiplayer protetto da anti-cheat a livello kernel non potrà funzionare; il gioco in singolo forse sì, se non lo richiede all'avvio.", 15, "anticheat"))

    # engine
    engine = None
    for marker, label in ENGINES:
        if folder_has(root, marker) or folder_has(os.path.dirname(exe), marker):
            engine = label; break
    if engine is None and re.search(rb"UnrealEngine|UE4Game|/Script/Engine", pe.data[:min(len(pe.data), 64 << 20)]):
        engine = "Unreal Engine"
    r["engine"] = engine
    if engine == "Unity (Mono)":
        factors.append(factor("block", "Unity con Mono", "Lo script del gioco (C#) viene compilato al volo da Mono: la ricompilazione statica non può tradurlo.", 100, "mono"))
    elif engine == "Unity (IL2CPP)":
        factors.append(factor("hard", "Unity IL2CPP", "Il gioco vero è in GameAssembly.dll e il motore in UnityPlayer.dll: entrambi vanno tradotti come moduli (MODULE_RULES).", 30, "il2cpp"))
    elif engine == "Unity":
        factors.append(factor("hard", "Unity", "Il motore è in UnityPlayer.dll, da tradurre come modulo.", 25, "unity"))
    elif engine == "Unreal Engine":
        factors.append(factor("info", "Unreal Engine", "Exe grande ma autosufficiente; il runtime ha già opzioni pensate per UE4 (cursori Windows, mouse grezzo).", 5, "unreal"))
    elif engine in ("Java", "NW.js", "Chromium (CEF)"):
        factors.append(factor("hard", engine, "Questo tipo di gioco non è codice nativo dell'exe: la ricompilazione non è l'approccio giusto.", 40, "nonnative"))

    # imports
    impl = implemented([os.path.join(fw, "runtime")], [os.path.expanduser("~/RecompStudio/Giochi/*/Sorgente/build/fw/*.o")]) if fw else set()
    all_imp = {}
    for d, fs in pe.imports.items(): all_imp.setdefault(d, []).extend(fs)
    delay = {d: fs for d, fs in pe.delay_imports.items()}
    # the game's own DLLs with code are translated with it (modules): count their imports instead of their exports
    try:
        import rs_project
        mods, mod_problems = rs_project.find_modules(exe)
    except Exception:
        mods, mod_problems = [], []
    mod_names = {m[0] + ".dll" for m in mods}
    compat = set()
    if impl:   # what Sorgente/compat.c will add (msvcrt of MinGW builds, imports by ordinal): see rs_compat.py
        try:
            import rs_compat
            code, _ = rs_compat.generate([exe] + [m[1] for m in mods], fw, impl=impl)
            compat = set(re.findall(r"^void (I_\w+)\(CPU", code, re.M)) | {
                "I_" + cname(n) for n in re.findall(r'!strcasecmp\(name, "([^"]+)"\)', code)}
            impl = impl | compat
        except Exception as e:
            print("compat: %s" % e, file=sys.stderr)
    dlls, missing, total, have = [], [], 0, 0
    def tally(imports, owner):
        nonlocal total, have
        for d, fs in sorted(imports.items()):
            fs = sorted(set(fs))
            if d in mod_names:
                dlls.append(dict(name=d, count=len(fs), missing=0, system=False, bundled=True, module=True, owner=owner))
                continue
            miss = [f for f in fs if "I_" + cname("%s!%s" % (d, f)) not in impl] if impl else []
            total += len(fs); have += len(fs) - len(miss)
            bundled = os.path.exists(os.path.join(os.path.dirname(exe), d)) or any(
                os.path.basename(p).lower() == d for p in glob.glob(os.path.join(os.path.dirname(exe), "*.dll")))
            dlls.append(dict(name=d, count=len(fs), missing=len(miss), system=is_system(d), bundled=bundled, module=False, owner=owner))
            missing.extend("%s!%s" % (d, f) + ("" if owner == "exe" else " (da %s)" % owner) for f in miss)
    tally(all_imp, "exe")
    module_info = []
    for name, path, size in mods:
        try:
            mp = PE(path)
        except Exception:
            continue
        imp = {}
        for d, fs in list(mp.imports.items()) + list(mp.delay_imports.items()): imp.setdefault(d, []).extend(fs)
        before = len(missing)
        tally(imp, name + ".dll")
        module_info.append(dict(name=name + ".dll", size_mb=round(os.path.getsize(path) / 1048576, 1), functions=len(mp.pdata()),
                                missing=len(missing) - before))
    r["imports"] = dict(total=total, implemented=have, coverage=round(100 * have / total, 1) if total else 100.0,
                        known_runtime_functions=len(impl), dlls=dlls, missing=missing,
                        delay_loaded=sorted(delay.keys()), modules=module_info)
    graphics = []
    for dll, label in GRAPHICS:
        if dll in all_imp or dll in delay: graphics.append(label)
    blob = pe.data.lower()
    for dll, label in GRAPHICS:
        if label not in graphics and dll.encode() in blob: graphics.append(label + " (caricato a run time)")
    # SDL games: what the game asks SDL for says which API it draws with (SDL itself names them all)
    sdl = {d: fs for d, fs in all_imp.items() if re.match(r"sdl[23]?\.dll$", d)}
    for d, fs in sdl.items():
        if any(f.startswith("SDL_Vulkan_") for f in fs): graphics.append("Vulkan (tramite %s)" % d)
        elif any(f.startswith("SDL_GL_") for f in fs): graphics.append("OpenGL (tramite %s)" % d)
        elif any(f.startswith(("SDL_CreateRenderer", "SDL_CreateTexture")) for f in fs): graphics.append("SDL renderer 2D (tramite %s)" % d)
    # SDL linked into the exe: its strings name every API (vulkan-1.dll, opengl32.dll, d3d11.dll ...), so the run-time
    # guesses above mean nothing. Games like that (Woof, many ports) mostly draw with SDL's 2D renderer.
    if not sdl and b"sdl_render_driver" in blob and b"sdl_video_" in blob:
        graphics = [g for g in graphics if "caricato a run time" not in g]
        if not graphics:
            graphics.append("SDL renderer 2D (SDL incluso nell'exe)" if b"sdl_render_scale_quality" in blob or b"sdl_createrenderer" in blob else "OpenGL (SDL incluso nell'exe)")
    # graphics may come from another game DLL (an engine DLL that loads OpenGL or Vulkan at run time)
    for name, path, size in mods:
        if name.startswith("sdl"): continue
        try: mblob = open(path, "rb").read().lower()
        except OSError: continue
        for dll, label in GRAPHICS:
            if not any(g.startswith(label) for g in graphics) and dll.encode() in mblob:
                graphics.append("%s (tramite %s.dll)" % (label, name))
    r["graphics"] = graphics
    gl = " ".join(graphics)
    if "Vulkan" in gl:
        factors.append(factor("ok", "Grafica Vulkan", "Supportata: KosmicKrisp (Vulkan su Metal) è incluso nell'app.", 0, "vulkan"))
    elif "SDL renderer 2D" in gl and "OpenGL" not in gl:
        factors.append(factor("info", "Grafica 2D di SDL", "SDL sceglie da solo il motore di disegno: su Windows prova prima Direct3D, che il runtime non ha, poi OpenGL. Recomp Studio avvia il gioco con SDL_RENDER_DRIVER=opengl.", 5, "sdl2d"))
    elif "OpenGL" in gl:
        factors.append(factor("ok", "Grafica OpenGL", "Supportata sul profilo core OpenGL 4.1 di macOS (non serve il driver Vulkan). Le estensioni più recenti possono mancare.", 5, "opengl"))
    if any(x in gl for x in ("Direct3D 11", "Direct3D 12")) and "Vulkan" not in gl and "OpenGL" not in gl:
        factors.append(factor("hard", "Grafica Direct3D 11/12",
                              "Il target x86-64 del framework implementa Vulkan e OpenGL, non Direct3D. Servirebbe aggiungere un livello D3D→Vulkan (ad esempio DXVK/VKD3D compilati per macOS): è il lavoro più grande.", 45, "d3d"))
    elif "Direct3D 9" in gl and "Vulkan" not in gl and "OpenGL" not in gl:
        factors.append(factor("hard", "Grafica Direct3D 9", "Nel target x86-64 Direct3D 9 non è implementato (DXVK esiste solo nel target win32 sperimentale).", 40, "d3d9"))
    if not graphics:
        factors.append(factor("info", "API grafica non riconosciuta", "Nessuna API grafica importata direttamente: il gioco forse la carica da una DLL del motore.", 5, "nographics"))

    # import coverage
    if impl:
        n = len(missing)
        sev = "ok" if n == 0 else "info" if n <= 10 else "warn" if n <= 60 else "hard"
        factors.append(factor(sev, "Funzioni Windows: %d/%d già implementate (%.0f%%)" % (have, total, r["imports"]["coverage"]),
                              ("Mancano %d funzioni: se il gioco le chiama, vanno scritte nel runtime. Molte sono rare o banali." % n) if n else
                              "Tutte le funzioni importate esistono già nel runtime.", min(35, n * 0.5), "coverage"))

    # code DLLs that come with the game
    steam = [d for d in dlls if d["owner"] == "exe" and d["name"].startswith("steam_api")]
    if steam:
        factors.append(factor("ok", "Steam API", "steam_api64.dll è sostituita dalla libreria Steam per Mac (achievement, cloud, overlay).", 0, "steam"))
    if module_info:
        big = sum(m["functions"] for m in module_info)
        factors.append(factor("info" if len(module_info) <= 3 else "warn", "%d DLL del gioco da tradurre" % len(module_info),
                              "Recomp Studio le traduce insieme all'exe (moduli): " + ", ".join(m["name"] for m in module_info) +
                              ". Le loro funzioni Windows sono contate sopra.", min(20, 3 * len(module_info)) + (5 if big > 50000 else 0), "dlls"))
    if mod_problems:
        factors.append(factor("hard", "DLL del gioco non traducibili", "; ".join(mod_problems), 20, "dllproblems"))
    unknown = [d["name"] for d in dlls if not d["system"] and not d["module"] and not d["name"].startswith("steam_api")
               and d["name"] not in ("bink2w64.dll",)]
    if unknown:
        factors.append(factor("warn", "DLL non trovate", "Importate ma non presenti né nel sistema né nella cartella del gioco: " + ", ".join(sorted(set(unknown))), min(20, 5 * len(set(unknown))), "unknowndll"))
    if delay:
        factors.append(factor("info", "DLL caricate in ritardo", ", ".join(sorted(delay)), 0, "delay"))

    # size
    if funcs > 150000: factors.append(factor("info", "Codice molto grande (%d funzioni)" % funcs, "Traduzione e compilazione lunghe; più casi limite da sistemare.", 10, "size"))
    elif funcs > 50000: factors.append(factor("info", "Codice grande (%d funzioni)" % funcs, "Compilazione di qualche decina di minuti.", 5, "size"))
    elif funcs == 0: factors.append(factor("warn", "Nessuna tabella delle eccezioni (.pdata)", "La ricerca delle funzioni sarà meno precisa.", 10, "nopdata"))

    if deep:
        ds = deep_scan(pe)
        r["deep"] = ds
        if ds is None:
            factors.append(factor("info", "Analisi approfondita non disponibile", "Serve capstone nell'ambiente Python.", 0, "nodeep"))
        else:
            if ds["avx"]:
                factors.append(factor("warn", "Istruzioni AVX (%d)" % ds["avx"],
                                      "Il traduttore non supporta AVX. Spesso sono percorsi alternativi scelti con CPUID (il runtime dichiara di non avere AVX), ma vanno verificati.", min(15, 3 + ds["avx"] // 500), "avx"))
            if ds["sse42_string"]:
                factors.append(factor("warn", "Istruzioni stringa SSE4.2 (%d)" % ds["sse42_string"], "pcmpistri & co. non sono supportate.", 5, "sse42"))
    r["factors"] = factors
    return r

def analyze_mac32(exe, fw, deep):
    m = MachO(exe)
    r = dict(kind="mac32", kind_label="Mac Intel 32-bit")
    app = exe.split("/Contents/MacOS/")[0] if "/Contents/MacOS/" in exe else None
    r["game_folder"] = os.path.dirname(app) if app else os.path.dirname(exe)
    r["text_lo"], r["text_hi"] = "%x" % m.text[0], "%x" % m.text[1]
    factors = []
    r["stats"] = dict(size_mb=round(len(m.data) / 1048576, 1), functions=len(m.functions), fat=m.fat,
                      sections=[dict(name="%s,%s" % (g, n), size=s, entropy=0, code=n == "__text") for g, n, a, s in m.sections])
    fwks = [os.path.basename(d).replace(".framework", "") if ".framework" in d else os.path.basename(d) for d in m.dylibs]
    r["frameworks"] = fwks
    r["engine"] = None
    joined = " ".join(m.dylibs)
    r["graphics"] = ["OpenGL"] if "OpenGL" in joined else []
    factors.append(factor("warn", "Hook del motore da scrivere a mano",
                          "Il target mac32 richiede di collegare in game32.c le funzioni del motore (avvio, frame, input) che l'app originale chiamava dal suo codice Cocoa.", 15, "hooks"))
    if len(m.functions) < 50:
        factors.append(factor("hard", "Eseguibile senza simboli", "Senza nomi di funzione è molto più difficile trovare i punti d'ingresso del motore.", 30, "stripped"))
    else:
        factors.append(factor("ok", "Simboli presenti (%d funzioni con nome)" % len(m.functions), "Confini e nomi delle funzioni esatti: aiuta molto.", 0, "symbols"))
    if "Carbon" in joined:
        factors.append(factor("warn", "Usa Carbon", "Il runtime copre la parte di Carbon usata dai giochi portati finora; giochi solo-Carbon richiedono più lavoro.", 15, "carbon"))
    if "QuickTime" in joined:
        factors.append(factor("hard", "Usa QuickTime", "QuickTime non esiste più e non è implementato nel runtime.", 25, "quicktime"))
    if "OpenGL" not in joined:
        factors.append(factor("hard", "Nessun OpenGL", "Il runtime mac32 gestisce giochi OpenGL.", 30, "nogl"))
    bundled = [d for d in m.dylibs if d.startswith("@")]
    if bundled:
        factors.append(factor("warn", "%d librerie incluse nel gioco" % len(bundled),
                              "Librerie con codice proprio (" + ", ".join(os.path.basename(b) for b in bundled[:6]) +
                              "): FMOD e Bink sono già implementati, le altre vanno sostituite.", min(30, 8 * len(bundled)), "dylibs"))
    impl = implemented([os.path.join(fw, "mac32", "runtime")]) if fw else set()
    und = sorted(set(m.undefined))
    miss = [u for u in und if "I_" + cname(u) not in impl] if impl else []
    r["imports"] = dict(total=len(und), implemented=len(und) - len(miss), coverage=round(100 * (len(und) - len(miss)) / len(und), 1) if und else 100.0,
                        known_runtime_functions=len(impl), dlls=[], missing=miss, delay_loaded=[])
    if impl:
        n = len(miss)
        factors.append(factor("ok" if not n else "info" if n <= 15 else "warn" if n <= 80 else "hard",
                              "Funzioni di sistema: %d/%d già implementate" % (len(und) - n, len(und)),
                              "Mancano %d funzioni importate." % n if n else "Tutte implementate.", min(35, n * 0.4), "coverage"))
    pat = re.compile(r"(main|init|start|frame|update|tick|run|loop|render|present|shutdown|quit)", re.I)
    r["entry_points"] = [n for a, n in sorted(m.functions) if pat.search(n) and "::" not in n][:40]
    r["factors"] = factors
    return r

VERDICTS = [(75, "Facile", "Buone probabilità che parta con poche modifiche."),
            (55, "Media", "Fattibile: aspettati di implementare alcune funzioni mancanti e sistemare qualche crash."),
            (35, "Difficile", "Richiede lavoro sul runtime o sulla traduzione. Claude Code può aiutare, ma serve pazienza."),
            (0, "Molto difficile", "Mancano parti importanti della piattaforma: è un progetto lungo.")]

def score(r):
    if any(f["severity"] == "block" for f in r["factors"]):
        return 0, "Non fattibile", "C'è un ostacolo che la ricompilazione statica non può superare (vedi sotto)."
    s = max(0, round(100 - sum(f["impact"] for f in r["factors"])))
    for th, v, d in VERDICTS:
        if s >= th: return s, v, d

def analyze(path, fw, deep=False, binary=None, extract_to=None):
    cands = candidates(path)
    top = binary or (cands[0][0] if cands else None)
    inst = installer_type(top) if top else None
    if inst and not binary:
        if extract_to:
            folder, msg = extract_installer(top, extract_to)
            if folder:
                r = analyze(folder, fw, deep)
                r["installer"] = dict(path=top, kind=inst)
                return r
        else:
            msg = "È un programma di installazione (%s): installa il gioco e trascina la cartella installata." % inst
        r0 = dict(input=os.path.abspath(path), binary=top, kind="installer", kind_label="Programma di installazione (%s)" % inst,
                  candidates=[dict(path=p, kind=k, score=s, reason=w) for p, k, s, w in cands[:20]],
                  factors=[factor("block", "È l'installer, non il gioco", msg, 100, "installer")])
        r0["score"], r0["verdict"], r0["verdict_detail"] = 0, "Non fattibile", msg
        r0.update(imports=dict(total=0, implemented=0, coverage=0, known_runtime_functions=0, dlls=[], missing=[], delay_loaded=[]),
                  graphics=[], engine=None, stats={})
        return r0
    r0 = dict(input=os.path.abspath(path), candidates=[dict(path=p, kind=k, score=s, reason=w) for p, k, s, w in cands[:20]])
    exe = binary or (cands[0][0] if cands else None)
    if not exe:
        r0.update(kind="none", kind_label="Nessun eseguibile trovato", factors=[factor("block", "Nessun eseguibile", "Nella cartella non c'è un .exe o un'app Mac.", 100)])
        r0["score"], r0["verdict"], r0["verdict_detail"] = 0, "Non fattibile", "Nessun eseguibile da analizzare."
        return r0
    k = kind_of(exe)
    r0["binary"] = exe
    try:
        if k == "win64": r = analyze_win64(exe, fw, deep)
        elif k == "mac32": r = analyze_mac32(exe, fw, deep)
        else:
            label = {"win32": "Windows 32-bit", "winarm64": "Windows ARM64", "mac64": "Mac 64-bit", "mac-other": "Mac (non Intel 32-bit)",
                     "dos": "DOS", "win-other": "Windows (altra architettura)"}.get(k, "Formato sconosciuto")
            why = {"win32": "I giochi Windows a 32 bit usano il target win32 del framework, ancora sperimentale e non gestito da Recomp Studio. Cerca la versione a 64 bit del gioco.",
                   "winarm64": "È la versione per Windows ARM64: Recomp-Framework traduce codice x86-64. Scarica la versione Windows x64 (spesso «win64» o «x64») del gioco.",
                   "mac64": "È già un'app Mac a 64 bit: se è Intel, gira con Rosetta senza bisogno di ricompilarla.",
                   }.get(k, "Recomp-Framework traduce eseguibili Windows x86-64 e Mac Intel 32-bit.")
            r = dict(kind=k, kind_label=label, factors=[factor("block", "Formato non supportato: " + label, why, 100, "format")])
    except Exception as e:
        r = dict(kind=k, kind_label=k, factors=[factor("block", "Analisi non riuscita", "%s: %s" % (type(e).__name__, e), 100, "error")])
    r0.update(r)
    r0["score"], r0["verdict"], r0["verdict_detail"] = score(r0)
    r0.setdefault("imports", dict(total=0, implemented=0, coverage=0, known_runtime_functions=0, dlls=[], missing=[], delay_loaded=[]))
    r0.setdefault("graphics", []); r0.setdefault("engine", None); r0.setdefault("stats", {})
    return r0

SEV_ICON = {"ok": "✅", "info": "ℹ️", "warn": "⚠️", "hard": "🟠", "block": "⛔"}

def markdown(r):
    L = ["# Report di fattibilità", "", "- **Input:** `%s`" % r["input"]]
    if r.get("installer"): L.append("- **Installer aperto:** `%s` (%s), senza eseguirlo" % (r["installer"]["path"], r["installer"]["kind"]))
    if r.get("binary"): L.append("- **Eseguibile analizzato:** `%s`" % r["binary"])
    L += ["- **Tipo:** %s" % r.get("kind_label", ""), "- **Motore:** %s" % (r.get("engine") or "non riconosciuto"),
          "- **Grafica:** %s" % (", ".join(r.get("graphics") or []) or "—"), "",
          "## Verdetto: %s (%d/100)" % (r["verdict"], r["score"]), "", r["verdict_detail"], "", "## Fattori", ""]
    order = {"block": 0, "hard": 1, "warn": 2, "info": 3, "ok": 4}
    for f in sorted(r["factors"], key=lambda f: order.get(f["severity"], 5)):
        L.append("- %s **%s** — %s" % (SEV_ICON.get(f["severity"], ""), f["title"], f["detail"]))
    imp = r.get("imports") or {}
    if imp.get("total"):
        L += ["", "## Funzioni importate", "", "%d importate, %d implementate dal runtime (%.1f%%)." % (imp["total"], imp["implemented"], imp["coverage"])]
        if imp.get("dlls"):
            L += ["", "| importata da | DLL | funzioni | mancanti | tipo |", "|---|---|---|---|---|"]
            for d in imp["dlls"]:
                kind = "tradotta col gioco" if d.get("module") else "sistema" if d["system"] else ("del gioco" if d["bundled"] else "non trovata")
                L.append("| %s | %s | %d | %d | %s |" % (d.get("owner", "exe"), d["name"], d["count"], d["missing"], kind))
        if imp.get("modules"):
            L += ["", "### DLL del gioco tradotte insieme all'exe", "", "| DLL | MB | funzioni | funzioni Windows mancanti |", "|---|---|---|---|"]
            for m in imp["modules"]:
                L.append("| %s | %.1f | %d | %d |" % (m["name"], m["size_mb"], m["functions"], m["missing"]))
        if imp.get("missing"):
            L += ["", "<details><summary>Funzioni mancanti (%d)</summary>" % len(imp["missing"]), "", "```"] + imp["missing"] + ["```", "</details>"]
    if r.get("entry_points"):
        L += ["", "## Possibili punti d'ingresso del motore", "", "```"] + r["entry_points"] + ["```"]
    if r.get("deep"):
        d = r["deep"]
        L += ["", "## Analisi delle istruzioni", "", "%d istruzioni in %d/%d funzioni%s. AVX: %d, SSE4.2 stringa: %d, x87: %d." % (
            d["instructions"], d["functions_scanned"], d["functions_total"], " (parziale)" if d["partial"] else "", d["avx"], d["sse42_string"], d["x87"])]
    if len(r.get("candidates", [])) > 1:
        L += ["", "## Altri eseguibili trovati", ""] + ["- `%s` (%s)" % (c["path"], c["kind"]) for c in r["candidates"][1:10]]
    return "\n".join(L) + "\n"

def main():
    a = sys.argv[1:]
    def opt(flag):
        if flag in a:
            i = a.index(flag); v = a[i + 1]; del a[i:i + 2]; return v
    fw, js, md, binary, ext = opt("--framework"), opt("--json"), opt("--md"), opt("--binary"), opt("--extract-to")
    deep = "--deep" in a
    if deep: a.remove("--deep")
    if not a:
        print(__doc__); sys.exit(2)
    r = analyze(a[0], fw, deep, binary, extract_to=ext)
    if md:
        with open(md, "w") as f: f.write(markdown(r))
    if js:
        with open(js, "w") as f: json.dump(r, f, indent=1, ensure_ascii=False)
    else:
        json.dump(r, sys.stdout, indent=1, ensure_ascii=False); print()

if __name__ == "__main__":
    main()
