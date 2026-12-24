#!/usr/bin/env python3
"""Measures what can be read out of a finished IPA (or .app) and fails when something is in it that must not be.

  ipa_report.py SmartCode.ipa Protected/rules.json [--json out.json]

Reads the Mach-O files itself instead of calling nm/strings/otool: GNU nm cannot read Mach-O and its error looks like
"0 symbols" when it is piped away (that mistake was in the report of build 139)."""
import base64, json, os, plistlib, re, struct, sys, tempfile, zipfile

MACHO = {0xFEEDFACF: "<", 0xCFFAEDFE: ">"}
SECRETS = re.compile(rb"GOCSPX-[A-Za-z0-9_-]{10,}|gh[posu]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|sk-(?:proj-|ant-)?[A-Za-z0-9_-]{30,}"
                     rb"|AKIA[0-9A-Z]{16}|-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----\s*[A-Za-z0-9+/]{20}|xox[bp]-[A-Za-z0-9-]{20,}|scs_[A-Za-z0-9_-]{30,}")
TESTCODE = [b"-seed-linked-accounts", b"-session-test", b"SessionTestServer", b"StreamDemoProvider", b"lena.beispiel@example.org", b"demo.invalid"]

def trie_names(t):
    """Names in the export trie (dyld uses it; stripping the symbol table does not touch it)."""
    def uleb(i):
        v = s = 0
        while True:
            b = t[i]; i += 1; v |= (b & 0x7F) << s; s += 7
            if not b & 0x80: return v, i
    out, stack, seen = [], [(0, b"")], set()
    while stack:
        i, prefix = stack.pop()
        if i in seen or i >= len(t): continue
        seen.add(i)
        size, i = uleb(i)
        if size: out.append(prefix)
        i += size
        for _ in range(t[i]) if i < len(t) else []:
            i = i + 1 if _ == 0 else i
            e = t.index(b"\0", i); label = t[i:e]
            child, i = uleb(e + 1)
            stack.append((child, prefix + label))
    return out

def macho(path):
    d = open(path, "rb").read()
    if struct.unpack("<I", d[:4])[0] != 0xFEEDFACF:
        raise SystemExit(f"{path}: not a thin 64-bit Mach-O file")
    n = struct.unpack("<I", d[16:20])[0]
    r = {"file": os.path.basename(path), "bytes": len(d), "pie": bool(struct.unpack("<I", d[24:28])[0] & 0x200000), "cryptid": None,
         "signed": False, "libraries": [], "sections": {}, "symbols": 0, "imported": 0, "exported": 0, "local": 0, "debug": 0, "swiftNames": 0,
         "exportTrie": 0, "exportTrieSwift": 0}
    p, sect = 32, {}
    for _ in range(n):
        cmd, size = struct.unpack("<II", d[p:p + 8])
        if cmd == 0x19:
            for i in range(struct.unpack("<I", d[p + 64:p + 68])[0]):
                q = p + 72 + 80 * i
                name = d[q:q + 16].rstrip(b"\0").decode()
                sz, off = struct.unpack("<QI", d[q + 40:q + 52])
                r["sections"][name] = r["sections"].get(name, 0) + sz
                sect.setdefault(name, d[off:off + sz])
        elif cmd == 0x2C: r["cryptid"] = struct.unpack("<I", d[p + 16:p + 20])[0]
        elif cmd == 0x1D: r["signed"] = True
        elif cmd in (0x22, 0x80000022, 0x80000033):
            o, z = struct.unpack("<II", d[p + 40:p + 48] if cmd != 0x80000033 else d[p + 8:p + 16])
            trie = trie_names(d[o:o + z]) if z else []
            r["exportTrie"], r["exportTrieSwift"] = len(trie), sum(x.startswith(b"_$s") for x in trie)
        elif cmd in (0xC, 0x80000018, 0x8000001F):
            o = struct.unpack("<I", d[p + 8:p + 12])[0]
            r["libraries"].append(d[p + o:p + size].split(b"\0")[0].decode())
        elif cmd == 0x2:
            so, ns, st, _ss = struct.unpack("<IIII", d[p + 8:p + 24])
            for i in range(ns):
                x, t, _sec, _desc, _v = struct.unpack("<IBBHQ", d[so + 16 * i:so + 16 * i + 16])
                name = d[st + x:d.index(b"\0", st + x)]
                r["symbols"] += 1
                if t & 0xE0: r["debug"] += 1; continue
                if t & 0x0E == 0: r["imported"] += 1; continue
                r["exported" if t & 1 else "local"] += 1
                if name.startswith((b"_$s", b"$s", b"_$S")): r["swiftNames"] += 1
        p += size
    names = lambda s: [x for x in sect.get(s, b"").split(b"\0") if x]
    r["reflectionNames"] = len(names("__swift5_reflstr"))
    r["typeRecords"] = r["sections"].get("__swift5_types", 0) // 4
    r["textStrings"] = len(names("__cstring"))
    return r, d

def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    src, rules = args[0], json.load(open(args[1], encoding="utf-8"))
    root = src
    if src.endswith(".ipa"):
        root = tempfile.mkdtemp()
        zipfile.ZipFile(src).extractall(root)
        root = os.path.join(root, "Payload", os.listdir(os.path.join(root, "Payload"))[0])
    info = plistlib.load(open(os.path.join(root, "Info.plist"), "rb"))
    files = [os.path.join(b, f) for b, _, fs in os.walk(root) for f in fs]
    bins, blobs, problems = [], {}, []
    for f in files:
        d = open(f, "rb").read()
        blobs[f] = d
        if len(d) > 4 and struct.unpack("<I", d[:4])[0] == 0xFEEDFACF: bins.append(macho(f)[0])
    out = {"bundle": info["CFBundleIdentifier"], "build": info["CFBundleVersion"], "files": len(files), "binaries": bins,
           "codeSignature": os.path.isdir(os.path.join(root, "_CodeSignature")), "infoPlistServer": info.get("SmartCodeServerURL")}
    # 1. Secrets and test code
    out["secrets"] = sorted({os.path.relpath(f, root) for f, d in blobs.items() if SECRETS.search(d)})
    out["testCode"] = sorted({t.decode() for d in blobs.values() for t in TESTCODE if t in d})
    if out["secrets"]: problems.append(f"possible secret in {out['secrets']}")
    if out["testCode"]: problems.append(f"test code: {out['testCode']}")
    # 2. Internal instructions: no longer stretch of them in any file, in UTF-8 or UTF-16
    readable = []
    for key, text in rules.items():
        parts = [p for l in text.split("\n") for p in (l[i:i + 40] for i in range(0, max(1, len(l) - 39), 40)) if len(p) == 40]
        hits = [p for p in parts if any(p.encode() in d or p.encode("utf-16-le") in d for d in blobs.values())]
        if hits: readable.append({"key": key, "parts": len(hits), "example": hits[0]})
    out["readableInstructions"] = readable
    if readable: problems.append(f"internal instructions readable: {[r['key'] for r in readable]}")
    sealed = os.path.join(root, "rules.dat")
    if os.path.exists(sealed):
        try:
            s = json.loads(blobs[sealed]); data = base64.b64decode(s["sealed"], validate=True)
            out["sealed"] = {"id": s["id"], "key": s["kid"], "bytes": len(data), "fields": sorted(s)}
            assert sorted(s) == ["id", "kid", "sealed", "v", "wrappedKey"] and len(data) > 28
        except Exception as e: problems.append(f"rules.dat is not the sealed file ({type(e).__name__})")
    else: problems.append("rules.dat is missing")
    # 3. Program code
    for b in bins:
        if b["debug"] > 1: problems.append(f"{b['file']}: {b['debug']} debug symbols")
        b["swiftNames"] = max(b["swiftNames"], b["exportTrieSwift"])
        if b["swiftNames"]: problems.append(f"{b['file']}: {b['swiftNames']} readable Swift function names")
        if b["cryptid"]: problems.append(f"{b['file']}: cryptid {b['cryptid']} (must be 0, only Apple encrypts apps)")
    left = [os.path.relpath(f, root) for f in files if re.search(r"\.(dSYM|map|xctest|swiftmodule|a|o)(/|$)", f) or f.endswith(".debug.dylib")]
    if left: problems.append(f"build leftovers: {left[:5]}")
    frameworks = os.path.join(root, "Frameworks")
    if os.path.isdir(frameworks):
        for f in os.listdir(frameworks):
            if f.endswith(".framework") and not os.path.exists(os.path.join(frameworks, f, f[:-10])): problems.append(f"{f} has no program file (SideStore could not sign it)")
    for b in bins:
        for l in b["libraries"]:
            if l.startswith("@rpath/") and not l.startswith("@rpath/libswift") and not os.path.exists(os.path.join(frameworks, l[7:])): problems.append(f"{b['file']} needs {l}, which is not in the app")
    out["problems"] = problems
    if "--json" in sys.argv: json.dump(out, open(sys.argv[sys.argv.index("--json") + 1], "w"), indent=1)
    for b in bins: b.pop("sections")
    print(json.dumps(out, indent=1, ensure_ascii=False))
    for p in problems: print(f"::error::{p}")
    sys.exit(1 if problems else 0)

main()
