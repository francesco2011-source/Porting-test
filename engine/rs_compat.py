"""Recomp Studio compatibility layer: Sorgente/compat.c, generated for each game from what it imports.

Fills gaps the framework's runtime has for common open-source builds, without changing the framework:
  - msvcrt.dll, the C runtime of MinGW builds (the runtime has the UCRT of MSVC builds): every function the runtime
    has under its UCRT name is forwarded to it; printf/scanf families and startup functions have shims; FILE pointers
    from msvcrt's __iob_func() are mapped to the UCRT streams.
  - imports by ordinal (ws2_32.dll!#115 ...): forwarded to the function the ordinal stands for.
  - imported variables (msvcrt _fmode, _commode, __initenv ...): rt_data_import(), used by the framework patch
    scripts/install/fwpatches/0001 (without the patch they stay unresolved, as before).
Rewritten by ./rs build and ./rs regen; never edit it (put game code in game.c).
"""
import os, re

import rs_analyze

ORDINALS = {
    "ws2_32.dll": {1: "accept", 2: "bind", 3: "closesocket", 4: "connect", 5: "getpeername", 6: "getsockname", 7: "getsockopt",
                   8: "htonl", 9: "htons", 10: "ioctlsocket", 11: "inet_addr", 12: "inet_ntoa", 13: "listen", 14: "ntohl",
                   15: "ntohs", 16: "recv", 17: "recvfrom", 18: "select", 19: "send", 20: "sendto", 21: "setsockopt",
                   22: "shutdown", 23: "socket", 51: "gethostbyaddr", 52: "gethostbyname", 53: "getprotobyname",
                   54: "getprotobynumber", 55: "getservbyname", 56: "getservbyport", 57: "gethostname", 111: "WSAGetLastError",
                   112: "WSASetLastError", 113: "WSACancelBlockingCall", 114: "WSAIsBlocking", 115: "WSAStartup",
                   116: "WSACleanup", 151: "__WSAFDIsSet"},
    "wsock32.dll": {1: "accept", 2: "bind", 3: "closesocket", 4: "connect", 8: "htonl", 9: "htons", 10: "ioctlsocket",
                    11: "inet_addr", 12: "inet_ntoa", 13: "listen", 14: "ntohl", 15: "ntohs", 16: "recv", 17: "recvfrom",
                    18: "select", 19: "send", 20: "sendto", 21: "setsockopt", 22: "shutdown", 23: "socket",
                    52: "gethostbyname", 57: "gethostname", 111: "WSAGetLastError", 115: "WSAStartup", 116: "WSACleanup"},
    "oleaut32.dll": {2: "SysAllocString", 3: "SysReAllocString", 4: "SysAllocStringLen", 5: "SysReAllocStringLen",
                     6: "SysFreeString", 7: "SysStringLen", 8: "VariantInit", 9: "VariantClear", 10: "VariantCopy",
                     12: "VariantChangeType", 147: "VariantChangeTypeEx", 149: "SysStringByteLen", 150: "SysAllocStringByteLen",
                     200: "GetErrorInfo", 201: "SetErrorInfo"},
    "dsound.dll": {1: "DirectSoundCreate", 2: "DirectSoundEnumerateA", 3: "DirectSoundEnumerateW", 6: "DirectSoundCaptureCreate",
                   7: "DirectSoundCaptureEnumerateA", 8: "DirectSoundCaptureEnumerateW", 11: "DirectSoundCreate8",
                   12: "DirectSoundCaptureCreate8"},
}

# msvcrt functions taking a FILE*: argument index
FILE_ARG = {"fclose": 0, "fflush": 0, "fgetc": 0, "getc": 0, "fgets": 2, "fputc": 1, "putc": 1, "fputs": 1, "fread": 3,
            "fwrite": 3, "fseek": 0, "_fseeki64": 0, "ftell": 0, "_ftelli64": 0, "feof": 0, "ferror": 0, "clearerr": 0,
            "rewind": 0, "setvbuf": 0, "_fileno": 0, "fileno": 0, "ungetc": 1, "fgetwc": 0, "fputwc": 1, "fgetws": 2,
            "fputws": 1, "_lock_file": 0, "_unlock_file": 0, "setbuf": 0, "fgetpos": 0, "fsetpos": 0}
# printf / scanf families: (fixed args, kind, FILE arg or None, wide)
VARIADIC = {
    "printf": (1, "fprintf", "stdout", False), "fprintf": (2, "fprintf", 0, False), "wprintf": (1, "fprintf", "stdout", True),
    "fwprintf": (2, "fprintf", 0, True), "vprintf": (1, "vfprintf", "stdout", False), "vfprintf": (2, "vfprintf", 0, False),
    "vwprintf": (1, "vfprintf", "stdout", True), "vfwprintf": (2, "vfprintf", 0, True),
    "sprintf": (2, "sprintf", None, False), "_snprintf": (3, "snprintf", None, False), "snprintf": (3, "snprintf99", None, False),
    "vsprintf": (2, "vsprintf", None, False), "_vsnprintf": (3, "vsnprintf", None, False), "vsnprintf": (3, "vsnprintf99", None, False),
    "swprintf": (2, "sprintf", None, True), "_snwprintf": (3, "snprintf", None, True), "_vsnwprintf": (3, "vsnprintf", None, True),
    "vswprintf": (2, "vsprintf", None, True), "_vscprintf": (1, "vscprintf", None, False), "_scprintf": (1, "scprintf", None, False),
    "_vscwprintf": (1, "vscprintf", None, True), "sscanf": (2, "sscanf", None, False), "swscanf": (2, "sscanf", None, True),
}
DATA = {"_fmode": "int32_t", "_commode": "int32_t", "__initenv": "env", "__winitenv": "env", "_environ": "env", "_wenviron": "env",
        "__argc": "argc", "__argv": "argv", "__wargv": "argv", "_acmdln": "cmdln", "_wcmdln": "cmdln", "__mb_cur_max": "one",
        "_iob": "iob", "_pctype": "pctype", "__lc_codepage": "int32_t", "_daylight": "int32_t", "_timezone": "int32_t",
        "_tzname": "tzname", "_sys_nerr": "int32_t", "__badioinfo": "zeros"}
# no-ops / simple shims
SIMPLE = {
    "__set_app_type": "", "_set_app_type": "", "__setusermatherr": "", "_lock": "", "_unlock": "",
    "__lconv_init": "RET(0);", "_amsg_exit": 'rt_log("[compat] msvcrt _amsg_exit(%d)\\n", (int)A0); exit(255);',
    "___lc_codepage_func": "RET(0);", "___mb_cur_max_func": "RET(1);", "__p__fmode": "RET((uint64_t)(uintptr_t)&g_fmode);",
    "__p__commode": "RET((uint64_t)(uintptr_t)&g_commode);", "_errno": "RET((uint64_t)(uintptr_t)&g_errno);",
    "__iob_func": "RET((uint64_t)(uintptr_t)g_iob);", "_onexit": "ONEXIT", "atexit": "ATEXIT",
    "__getmainargs": "MAINARGS", "__wgetmainargs": "WMAINARGS", "__C_specific_handler": "RET(1);",
    "signal": "RET(0);", "_setjmp": "SETJMP", "longjmp": "LONGJMP",
}


def implemented(fw):
    return rs_analyze.implemented([os.path.join(fw, "runtime")])


def ucrt_target(name, impl):
    """The runtime's UCRT function for a msvcrt name, or None."""
    for cand in (name, name.lstrip("_") if name.startswith("_") and not name.startswith("__") else None, "_" + name):
        if not cand: continue
        pre = "_dll_" + cand
        hits = sorted(f for f in impl if f.endswith(pre) and (f.startswith("I_api_ms_win_crt_") or f.startswith("I_ucrtbase_dll_")
                                                              or f.startswith("I_vcruntime140_dll_")))
        if hits: return hits[0]
    return None


def imports_of(paths):
    out = {}
    for p in paths:
        try: pe = rs_analyze.PE(p)
        except Exception: continue
        for d, fs in list(pe.imports.items()) + list(pe.delay_imports.items()):
            out.setdefault(d.lower(), set()).update(fs)
    return out


def _has(path, needle):
    try:
        with open(path, "rb") as f: return needle in f.read()
    except OSError: return False


def cname(s): return re.sub(r"[^A-Za-z0-9_]", "_", s)


def generate(binaries, fw, impl=None):
    """C source of compat.c for the given exe + DLLs; ('', []) when nothing is needed. Second value: names left out."""
    impl = impl if impl is not None else implemented(fw)
    imps = imports_of(binaries)
    body, decls, left = [], set(), []
    def target(t):
        decls.add("void %s(CPU *c);" % t); return t
    acrt = "I_api_ms_win_crt_stdio_l1_1_0_dll___acrt_iob_func"
    have_iob = acrt in impl
    data = []
    for dll, names in sorted(imps.items()):
        if dll in ORDINALS:
            for n in sorted(names):
                m = re.match(r"#(\d+)$", n)
                if not m: continue
                real = ORDINALS[dll].get(int(m.group(1)))
                me = "I_" + cname("%s!%s" % (dll, n))
                t = "I_" + cname("%s!%s" % (dll, real)) if real else None
                if me in impl: continue
                if t and t in impl: body.append("void %s(CPU *c) { %s(c); }   // %s" % (me, target(t), real))
                else: left.append("%s!%s" % (dll, n) + (" (%s)" % real if real else ""))
        if dll != "msvcrt.dll": continue
        for n in sorted(names):
            me = "I_" + cname("msvcrt.dll!" + n)
            if me in impl: continue
            if n in DATA:
                data.append(n); continue
            if n in SIMPLE:
                code = SIMPLE[n]
                if code == "ONEXIT": code = "uint64_t a[1] = { A0 }; uint64_t f = A0; call_with(c, %s, 1, a); RET(f);" % target("I_api_ms_win_crt_runtime_l1_1_0_dll__crt_atexit")
                elif code == "ATEXIT": code = "uint64_t a[1] = { A0 }; call_with(c, %s, 1, a); RET(0);" % target("I_api_ms_win_crt_runtime_l1_1_0_dll__crt_atexit")
                elif code in ("MAINARGS", "WMAINARGS"): code = "mainargs(c, %d);" % (code == "WMAINARGS")
                elif code == "SETJMP":   # the translator turns every call to it into rt_setjmp_site; the slot is never called
                    code = 'rt_log("[compat] msvcrt _setjmp called directly\\n"); RET(0);'
                elif code == "LONGJMP": code = "rt_longjmp(c, c->rcx, (uint32_t)c->rdx);"
                body.append("void %s(CPU *c) { %s }" % (me, code)); continue
            if n in VARIADIC:
                fixed, kind, farg, wide = VARIADIC[n]
                s = variadic(me, fixed, kind, farg, wide, impl, target)
                if s: body.append(s)
                else: left.append("msvcrt.dll!" + n)
                continue
            t = ucrt_target(n, impl)
            if not t:
                left.append("msvcrt.dll!" + n); continue
            target(t)
            if n in FILE_ARG and have_iob:
                k = FILE_ARG[n]
                reg = ["c->rcx", "c->rdx", "c->r8", "c->r9"][k] if k < 4 else None
                if reg: body.append("void %s(CPU *c) { %s = fix_file(c, %s); %s(c); }" % (me, reg, reg, t))
                else: body.append("void %s(CPU *c) { wr64(c->rsp + 8 + 8 * %d, fix_file(c, rd64(c->rsp + 8 + 8 * %d))); %s(c); }" % (me, k, k, t))
            else:
                body.append("void %s(CPU *c) { %s(c); }" % (me, t))
    # SDL picks Direct3D first on Windows, which the runtime does not have: point its 2D renderer at OpenGL
    # (read through the framework patch, which passes SDL_* host variables to the game; an explicit value wins).
    sdl = any(re.match(r"sdl[23]?\.dll$", d) for d in imps) or any(_has(b, b"SDL_RENDER_DRIVER") for b in binaries)
    if sdl:
        body.append('__attribute__((constructor)) static void compat_sdl_env(void) { setenv("SDL_RENDER_DRIVER", "opengl", 0); }')
    blobs = data_dlls(binaries, imps)
    if not body and not data and not blobs: return "", left
    if have_iob: target(acrt)
    target("I_kernel32_dll_GetCommandLineA")
    src = [HEADER, "\n".join(sorted(decls)), HELPERS.replace("@IOB@", "1" if have_iob else "0"),
           "// ---- forwarded and shimmed imports ----"] + body
    src.append(data_imports(data, blobs))
    return "\n".join(src) + "\n", left


def variadic(me, fixed, kind, farg, wide, impl, target):
    st = "I_api_ms_win_crt_stdio_l1_1_0_dll___stdio_common_"
    W = "w" if wide else ""
    opts = "0x4ull" if wide else "0"   # legacy wide specifiers: %s in a wide format is a wide string, as msvcrt does
    spill = "spill(c, %d); uint64_t va = c->rsp + 8 + 8 * %d;" % (fixed, fixed)
    lastva = ["c->rcx", "c->rdx", "c->r8", "c->r9"][fixed]   # v* functions: the va_list is the argument after the fixed ones
    if kind in ("fprintf", "vfprintf"):
        t = st + "vf%sprintf" % W
        if t not in impl: return None
        f = "std_file(c, 1)" if farg == "stdout" else "fix_file(c, c->rcx)"
        fmt = "c->rcx" if farg == "stdout" else "c->rdx"
        va = spill if kind == "fprintf" else "uint64_t va = %s;" % lastva
        return "void %s(CPU *c) { %s uint64_t fmt = %s, f = %s; uint64_t a[5] = { %s, f, fmt, 0, va }; call_with(c, %s, 5, a); }" % (
            me, va, fmt, f, opts, target(t))
    if kind in ("sprintf", "snprintf", "snprintf99", "vsprintf", "vsnprintf", "vsnprintf99", "vscprintf", "scprintf"):
        t = st + "vs%sprintf" % W
        if t not in impl: return None
        o = {"snprintf": "0x1ull", "vsnprintf": "0x1ull", "snprintf99": "0x2ull", "vsnprintf99": "0x2ull", "vscprintf": "0x2ull", "scprintf": "0x2ull"}.get(kind, "0")
        o = "(%s | %s)" % (o, opts)
        va = spill if kind in ("sprintf", "snprintf", "snprintf99", "scprintf") else "uint64_t va = %s;" % lastva
        if kind in ("sprintf", "vsprintf"): args = "%s, c->rcx, (uint64_t)-1, c->rdx, 0, va" % o
        elif kind in ("vscprintf", "scprintf"): args = "%s, 0, 0, c->rcx, 0, va" % o
        else: args = "%s, c->rcx, c->rdx, c->r8, 0, va" % o
        return "void %s(CPU *c) { %s uint64_t a[6] = { %s }; call_with(c, %s, 6, a); }" % (me, va, args, target(t))
    if kind == "sscanf":
        t = st + "vs%sscanf" % W
        if t not in impl: return None
        return "void %s(CPU *c) { %s uint64_t a[6] = { 0, c->rcx, (uint64_t)-1, c->rdx, 0, va }; call_with(c, %s, 6, a); }" % (me, spill, target(t))
    return None


def data_imports(names, blobs):
    """rt_data_import(): msvcrt variables, and exports of data-only DLLs (icudt*.dll ...) embedded with .incbin."""
    decl, L = [], []
    for n in names:
        k = DATA[n]
        expr = {"int32_t": "&g_%s" % cname(n), "env": "&g_envp", "argc": "&g_argc", "argv": "&g_argvp", "cmdln": "&g_cmdlnp",
                "one": "&g_one", "iob": "g_iob", "pctype": "&g_pctypep", "tzname": "g_tzname", "zeros": "g_zeros"}[k]
        if k == "int32_t": decl.append("static int32_t g_%s;" % cname(n))
        L.append("    if (!strcasecmp(name, \"msvcrt.dll!%s\")) return (uint64_t)(uintptr_t)%s;" % (n, expr))
    for i, (dll, path, syms) in enumerate(blobs):
        sym = "rs_blob_%d" % i
        # the whole DLL file, 4 KiB aligned; an export is the blob plus its file offset (data sections need no relocation)
        decl.append('__asm__(".section __DATA,__rsblob%d\\n.p2align 12\\n.globl _%s\\n_%s:\\n.incbin \\"%s\\"\\n.text");' % (i, sym, sym, path.replace('"', '\\"')))
        decl.append("extern const uint8_t %s[];" % sym)
        for name, off in syms:
            L.append("    if (!strcasecmp(name, \"%s!%s\")) return (uint64_t)(uintptr_t)(%s + 0x%x);" % (dll, name, sym, off))
    head = ["", "// ---- imported variables, bound by the framework patch fwpatches/0001 ----"] + decl
    return "\n".join(head + ["uint64_t rt_data_import(const char *name) {"] + L + ["    return 0;", "}"])


def data_dlls(binaries, imps):
    """Data-only DLLs next to the game (no code, e.g. ICU's icudt78.dll) whose exports are imported: [(dll, path, [(name, offset)])]."""
    out = []
    folder = os.path.dirname(binaries[0]) if binaries else ""
    for dll, names in sorted(imps.items()):
        path = os.path.join(folder, dll)
        if rs_analyze.is_system(dll) or not os.path.exists(path): continue
        try: pe = rs_analyze.PE(path)
        except Exception: continue
        if any(sec["chars"] & 0x20000000 for sec in pe.sections): continue
        exp = pe.exports()
        syms = [(n, pe.off(exp[n])) for n in sorted(names) if n in exp and pe.off(exp[n]) is not None]
        if syms: out.append((dll, os.path.realpath(path), syms))
    return out


HEADER = """// Generated by Recomp Studio (rs_compat.py) from the game's imports: rewritten by ./rs build. Do not edit:
// game-specific code goes in game.c. See the comment at the top of rs_compat.py for what this covers.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>
#include "rt.h"
"""

HELPERS = r"""
#define COMPAT_IOB @IOB@
void rt_longjmp(CPU *c, uint64_t buf, uint32_t value);
// Call another import's implementation with a fresh argument frame (a[0..3] in registers, the rest on a scratch stack).
static void call_with(CPU *c, void (*fn)(CPU *), int n, const uint64_t *a) {
    CPU d = *c; uint64_t frame[16] = {0};
    d.rcx = n > 0 ? a[0] : 0; d.rdx = n > 1 ? a[1] : 0; d.r8 = n > 2 ? a[2] : 0; d.r9 = n > 3 ? a[3] : 0;
    for (int i = 4; i < n && i < 12; i++) frame[1 + i] = a[i];
    d.rsp = (uint64_t)(uintptr_t)frame;
    fn(&d);
    c->rax = d.rax; c->xmm[0] = d.xmm[0];
}
// Varargs: the callee's home slots receive the register arguments after the fixed ones, so they lie in memory in order.
static void spill(CPU *c, int fixed) {
    uint64_t r[4] = { c->rcx, c->rdx, c->r8, c->r9 };
    for (int i = fixed; i < 4; i++) wr64(c->rsp + 8 + 8 * i, r[i]);
}
static int32_t g_fmode, g_commode, g_errno, g_one = 1;
// msvcrt's FILE array (__iob_func, _iob): three 48-byte FILEs, mapped to the UCRT's streams when passed back.
static uint8_t g_iob[3 * 48];
static uint64_t std_file(CPU *c, int i) {
#if COMPAT_IOB
    uint64_t a[1] = { (uint64_t)i }; uint64_t keep = c->rax;
    call_with(c, I_api_ms_win_crt_stdio_l1_1_0_dll___acrt_iob_func, 1, a);
    uint64_t f = c->rax; c->rax = keep; return f;
#else
    return 0;
#endif
}
static uint64_t fix_file(CPU *c, uint64_t f) {
    uint64_t b = (uint64_t)(uintptr_t)g_iob;
    return f >= b && f < b + sizeof g_iob ? std_file(c, (int)((f - b) / 48)) : f;
}
// __getmainargs / __wgetmainargs: argc, argv and an empty environment, from GetCommandLineA
static int32_t g_argc; static uint64_t g_argvp, g_wargvp, g_envp, g_cmdlnp, g_pctypep;
static uint64_t g_env[1], g_tzname[2]; static uint8_t g_zeros[256];
static uint16_t g_pctype[257];
static void fill_args(CPU *c) {
    static int done; if (done) return; done = 1;
    static char *argv[64]; static uint16_t *wargv[64]; static char line[4096];
    uint64_t keep = c->rax; call_with(c, I_kernel32_dll_GetCommandLineA, 0, NULL);
    const char *cl = (const char *)(uintptr_t)c->rax; c->rax = keep;
    snprintf(line, sizeof line, "%s", cl && *cl ? cl : "game.exe");
    g_cmdlnp = (uint64_t)(uintptr_t)strdup(line);
    char *p = line; int n = 0;
    while (*p && n < 63) {
        while (*p == ' ') p++;
        if (!*p) break;
        char *s = p, *o = p; int q = 0;
        for (; *p && (q || *p != ' '); p++) { if (*p == '"') q = !q; else *o++ = *p; }
        if (*p) p++;
        *o = 0; argv[n++] = s;
    }
    argv[n] = NULL; g_argc = n;
    for (int i = 0; i < n; i++) { size_t k = strlen(argv[i]); wargv[i] = calloc(k + 1, 2); for (size_t j = 0; j < k; j++) wargv[i][j] = (uint8_t)argv[i][j]; }
    g_argvp = (uint64_t)(uintptr_t)argv; g_wargvp = (uint64_t)(uintptr_t)wargv; g_envp = (uint64_t)(uintptr_t)g_env;
}
__attribute__((constructor)) static void init_pctype(void) {
    for (int i = 0; i < 256; i++) {   // C-locale character classes (_UPPER 1, _LOWER 2, _DIGIT 4, _SPACE 8, _PUNCT 16, _CONTROL 32, _BLANK 64, _HEX 128)
        uint16_t v = 0;
        if (i >= 'A' && i <= 'Z') v |= 1 | 0x100; if (i >= 'a' && i <= 'z') v |= 2 | 0x100; if (i >= '0' && i <= '9') v |= 4;
        if (i == ' ' || (i >= 9 && i <= 13)) v |= 8; if (i < 32 || i == 127) v |= 32; if (i == ' ' || i == '\t') v |= 64;
        if ((i >= '0' && i <= '9') || (i >= 'a' && i <= 'f') || (i >= 'A' && i <= 'F')) v |= 128;
        if (i > 32 && i < 127 && !(v & (1 | 2 | 4))) v |= 16;
        g_pctype[i + 1] = v;
    }
    g_pctypep = (uint64_t)(uintptr_t)(g_pctype + 1);
}
static void mainargs(CPU *c, int wide) {
    fill_args(c);
    if (c->rcx) wr32(c->rcx, (uint32_t)g_argc);
    if (c->rdx) wr64(c->rdx, wide ? g_wargvp : g_argvp);
    if (c->r8) wr64(c->r8, g_envp);
    RET(0);
}
"""
