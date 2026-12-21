#!/usr/bin/env python3
"""Standalone build/test script for moui (Linux, macOS, BSD, Windows). Python >= 3.10, stdlib only.

Usage: ./build.py <target> [asan] [-- args]
  targets: check (default) | test | deps | clean-deps
  deps: downloads and builds clay, freetype, harfbuzz into deps/, and NotoColorEmoji.ttf
        into testdata/fonts/ (used by standalone tests and CI).

Host apps can import this module (e.g. via importlib) and call:
  collections()  -> ['-collection:gui=...', '-collection:deps=...']
  deps()         -> downloads and builds clay, freetype, harfbuzz into deps/
"""

import hashlib
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import tarfile
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent
DEPS_DIR = ROOT / "deps"
CACHE = DEPS_DIR / "cache"
LIB_DIR = DEPS_DIR / "lib"
TEST_ASSETS = ROOT / "testdata"
EMOJI_FONT = TEST_ASSETS / "fonts" / "NotoColorEmoji.ttf"

IS_WIN = sys.platform == "win32"
IS_MAC = sys.platform == "darwin"
IS_BSD = sys.platform.startswith(("freebsd", "openbsd", "netbsd"))
LIB = ".lib" if IS_WIN else ".a"
EXE = ".exe" if IS_WIN else ""
TEST_TIMEOUT_S = 60

VET = ["-vet", "-strict-style"]
LINK = ["-extra-linker-flags:-L/usr/local/lib"] if IS_BSD else []
COLLECTIONS = [f"-collection:gui={ROOT}", f"-collection:deps={DEPS_DIR}"]

DEPS = {
    "clay": (
        "e6cc36941ab2af5d81107617039d6f527a1c660b",
        "e356d1ceec37d2fa29709f600789b6cd8cfa42272a5f05b99194b360945e0334",
        "https://github.com/nicbarker/clay/archive/{v}.tar.gz",
    ),
    "noto-emoji-colrv1": (
        "v2.051",
        "0ae57fe58645638523ba35f388d93739d292539a9acb84df5700c81b1e1a28d2",
        "https://github.com/googlefonts/noto-emoji/raw/{v}/fonts/Noto-COLRv1.ttf",
    ),
    "freetype": (
        "2-15-0",
        "87c7f1f8699b91e89f773f7dcfa505b044e1dae67f62a55d4e29c3afdcac4fb8",
        "https://github.com/freetype/freetype/archive/refs/tags/VER-{v}.tar.gz",
    ),
    "harfbuzz": (
        "15.2.0",
        "e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb",
        "https://github.com/harfbuzz/harfbuzz/releases/download/{v}/harfbuzz-{v}.tar.xz",
    ),
}

FREETYPE_SOURCES = [
    "base/ftsystem.c", "base/ftinit.c", "base/ftdebug.c", "base/ftbase.c", "base/ftbitmap.c",
    "base/ftglyph.c", "sfnt/sfnt.c", "truetype/truetype.c", "smooth/smooth.c", "autofit/autofit.c",
    "psnames/psnames.c",
]
FREETYPE_CONFIG = ["ft_config.h", "ft_modules.h", "ft_options.h"]

HARFBUZZ_DEFINES = [
    "NDEBUG",
    "HB_NO_OPEN",
    "HB_NO_MMAP",
    "HB_NO_GETENV",
    "HB_NO_SETLOCALE",
    "HB_NO_BUFFER_SERIALIZE",
    "HB_NO_BUFFER_MESSAGE",
    "HB_NO_BUFFER_VERIFY",
    "hb_malloc_impl=hb_malloc_impl",
    "hb_calloc_impl=hb_calloc_impl",
    "hb_realloc_impl=hb_realloc_impl",
    "hb_free_impl=hb_free_impl",
]

CLAY_WASM_BRANCH = "} else when ODIN_ARCH == .wasm32 || ODIN_ARCH == .wasm64p32 {"
CLAY_BSD_BRANCH = (
    "} else when ODIN_OS == .FreeBSD || ODIN_OS == .OpenBSD || ODIN_OS == .NetBSD {\n"
    '\tforeign import Clay "bsd/clay.a"\n'
)
CLAY_LINUX_BRANCH = "} else when ODIN_OS == .Linux {"
CLAY_ANDROID_BRANCH = (
    "} else when ODIN_PLATFORM_SUBTARGET == .Android {\n"
    '\tforeign import Clay {"android/arm64-v8a/clay.a" when ODIN_ARCH == .arm64 else "android/x86_64/clay.a"}\n'
)
CLAY_CONTEXT_DECL = "Clay_Context *Clay__currentContext;"
CLAY_CONTEXT_TLS = (
    "#if defined(_MSC_VER) && !defined(__clang__)\n"
    "__declspec(thread) Clay_Context *Clay__currentContext;\n"
    "#else\n"
    "_Thread_local Clay_Context *Clay__currentContext;\n"
    "#endif"
)


def die(msg):
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def run(cmd, cwd=ROOT, env=None):
    r = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env)
    if r.returncode != 0:
        sys.exit(r.returncode)


def capture(cmd, timeout=None, cwd=ROOT):
    try:
        r = subprocess.run(
            [str(c) for c in cmd],
            cwd=cwd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
            timeout=timeout,
        )
        return r.returncode, r.stdout
    except subprocess.TimeoutExpired as e:
        out = e.stdout.decode(errors="replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        return None, out


def odin_root():
    r = subprocess.run(["odin", "root"], stdout=subprocess.PIPE, text=True)
    if r.returncode != 0:
        die("odin not found on PATH")
    return Path(r.stdout.strip())


def check_vendor_stb():
    """stb is shipped as source only on Linux/BSD: build it once into the Odin install."""
    if IS_WIN or IS_MAC:
        return
    root = odin_root()
    if (root / "vendor/stb/lib/stb_image.a").exists():
        return
    print("odin vendor: building vendor/stb/src")
    run(["sh", "build_stb.sh", "unix"], cwd=root / "vendor/stb/src")


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def file_hashes(paths):
    return [f"{p.name}:{sha256(p)}" for p in paths]


def fetch(name):
    ver, want, url_tmpl = DEPS[name]
    url = url_tmpl.format(v=ver)
    filename = url.split("/")[-1]
    ext = ".tar.xz" if filename.endswith(".tar.xz") else "".join(Path(filename).suffixes[-2:] if filename.endswith(".tar.gz") else [Path(filename).suffix])
    dst = CACHE / f"{name}-{ver}{ext}"
    CACHE.mkdir(parents=True, exist_ok=True)
    if dst.exists():
        if sha256(dst) == want:
            return dst
        dst.unlink()
    print(f"deps: downloading {name} {ver}")
    tmp = dst.with_suffix(dst.suffix + ".part")
    urllib.request.urlretrieve(url, tmp)
    got = sha256(tmp)
    if got != want:
        tmp.unlink()
        die(f"{name}: sha256 mismatch (got {got}, want {want})")
    tmp.replace(dst)
    return dst


def stamp_path(key):
    return DEPS_DIR / f"{key}.stamp"


def up_to_date(key, content, outputs):
    s = stamp_path(key)
    return s.exists() and s.read_text() == content and all(o.exists() for o in outputs)


def write_stamp(key, content):
    DEPS_DIR.mkdir(parents=True, exist_ok=True)
    stamp_path(key).write_text(content)


def unpack(name, dst, mapping, patch=None, extra=()):
    ver, want, _ = DEPS[name]
    key = "\n".join([name, ver, want, *extra])
    outputs = list(mapping.values())
    if up_to_date(f"{name}.src", key, outputs):
        return
    tarball = fetch(name)
    if dst.exists():
        shutil.rmtree(dst)
    dst.mkdir(parents=True, exist_ok=True)
    with tarfile.open(tarball, "r:*") as tf:
        for src_pat, out_path in mapping.items():
            if src_pat.endswith("/"):
                out_path.mkdir(parents=True, exist_ok=True)
            for m in tf.getmembers():
                parts = m.name.split("/", 1)
                if len(parts) < 2:
                    continue
                rel = parts[1]
                if src_pat.endswith("/") and rel.startswith(src_pat) and m.isfile():
                    target = out_path / rel[len(src_pat):]
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with tf.extractfile(m) as src_f:
                        target.write_bytes(src_f.read())
                elif rel == src_pat and m.isfile():
                    out_path.parent.mkdir(parents=True, exist_ok=True)
                    with tf.extractfile(m) as src_f:
                        out_path.write_bytes(src_f.read())
    if patch:
        patch()
    write_stamp(f"{name}.src", key)


@dataclass
class Target:
    name: str
    cc: tuple
    cxx: tuple
    ar: str
    msvc: bool
    lib_dir: Path
    clay_dir: str


def clay_lib_dir():
    if IS_WIN:
        return "windows"
    if IS_MAC:
        return "macos-arm64" if platform.machine() == "arm64" else "macos"
    if IS_BSD:
        return "bsd"
    return "linux"


def host_target():
    if IS_WIN:
        return Target("host", ("cl",), ("cl",), "lib", True, LIB_DIR, clay_lib_dir())
    cc = tuple(shlex.split(os.environ.get("CC", "cc")))
    cxx = tuple(shlex.split(os.environ.get("CXX", "c++")))
    return Target("host", cc, cxx, os.environ.get("AR", "ar"), False, LIB_DIR, clay_lib_dir())


def c_flags(t, opt, cxx=False, hidden=False):
    if t.msvc:
        flags = ["/nologo", "/c", opt.replace("-O", "/O"), "/MT", "/W0"]
        if cxx:
            flags += ["/std:c++17", "/EHs-c-", "/GR-"]
        return flags
    flags = [opt, "-fPIC", "-w", "-ffunction-sections", "-fdata-sections"]
    if hidden:
        flags += ["-fvisibility=hidden"]
    if cxx:
        flags += ["-std=c++17", "-fno-exceptions", "-fno-rtti"]
    return flags


def c_lib(t, out, sources, opt, defines=(), includes=(), force_include=None, cxx=False, hidden=False):
    if not isinstance(sources, (list, tuple)):
        sources = [sources]
    out.parent.mkdir(parents=True, exist_ok=True)
    build_dir = DEPS_DIR / "build" / out.stem
    if build_dir.exists():
        shutil.rmtree(build_dir)
    build_dir.mkdir(parents=True, exist_ok=True)
    objs = []
    compiler = t.cxx if cxx else t.cc
    base = c_flags(t, opt, cxx=cxx, hidden=hidden)
    for src in sources:
        obj = build_dir / (src.stem + (".obj" if t.msvc else ".o"))
        objs.append(obj)
        cmd = [*compiler, *base]
        if t.msvc:
            cmd += [f"/D{d}" for d in defines] + [f"/I{i}" for i in includes]
            if force_include:
                cmd += [f"/FI{force_include}"]
            cmd += [f"/Fo{obj}", str(src)]
        else:
            cmd += [f"-D{d}" for d in defines] + [f"-I{i}" for i in includes]
            if force_include:
                cmd += ["-include", str(force_include)]
            cmd += ["-c", str(src), "-o", str(obj)]
        run(cmd)
    if out.exists():
        out.unlink()
    if t.msvc:
        run([t.ar, "/nologo", f"/OUT:{out}", *objs])
    else:
        run([t.ar, "rcs", out, *objs])


def build_lib(t, name, out, key_parts, build_fn):
    key = "\n".join([t.name, *key_parts])
    if up_to_date(f"{name}.{t.name}", key, [out]):
        return
    build_fn()
    write_stamp(f"{name}.{t.name}", key)


def patch_clay():
    f = DEPS_DIR / "clay" / "clay.odin"
    src = f.read_text()
    if CLAY_WASM_BRANCH not in src or CLAY_LINUX_BRANCH not in src:
        die("clay.odin changed upstream: update patch_clay in build.py")
    src = src.replace(CLAY_WASM_BRANCH, CLAY_BSD_BRANCH + CLAY_WASM_BRANCH, 1)
    f.write_text(src.replace(CLAY_LINUX_BRANCH, CLAY_ANDROID_BRANCH + CLAY_LINUX_BRANCH, 1))
    c = DEPS_DIR / "clay" / "clay.c"
    src = c.read_text()
    if src.count(CLAY_CONTEXT_DECL) != 1:
        die("clay.h changed upstream: update patch_clay in build.py")
    c.write_text(src.replace(CLAY_CONTEXT_DECL, CLAY_CONTEXT_TLS, 1))


def collections():
    """Odin -collection flags for host apps using moui (gui: and deps: for clay)."""
    return list(COLLECTIONS)


def copy_runtime_dlls():
    """Windows: SDL3 is linked as a DLL; Odin ships it, so copy it next to the test binaries."""
    if not IS_WIN:
        return
    dll = odin_root() / "vendor/sdl3/SDL3.dll"
    if not dll.exists():
        die(f"{dll} not found in the Odin install")
    out = ROOT / "build" / dll.name
    out.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(dll, out)


def deps(target=None):
    """Downloads and builds clay, freetype, and harfbuzz into moui/deps/."""
    t = target or host_target()
    if target is None:
        check_vendor_stb()
    # clay
    d = DEPS_DIR / "clay"
    unpack(
        "clay", d,
        {"clay.h": d / "clay.c", "bindings/odin/clay-odin/clay.odin": d / "clay.odin"},
        patch=patch_clay, extra=(CLAY_BSD_BRANCH, CLAY_ANDROID_BRANCH, CLAY_CONTEXT_TLS),
    )
    out = d / t.clay_dir / f"clay{LIB}"
    build_lib(t, "clay", out, [*c_flags(t, "-O3"), CLAY_CONTEXT_TLS],
              lambda: c_lib(t, out, d / "clay.c", "-O3", ["CLAY_IMPLEMENTATION"]))

    # freetype
    d = DEPS_DIR / "freetype"
    modules = sorted({s.split("/")[0] for s in FREETYPE_SOURCES})
    unpack("freetype", d, {
        "include/": d / "include",
        **{f"src/{m}/": d / "src" / m for m in modules},
        "LICENSE.TXT": d / "LICENSE.TXT",
        "docs/FTL.TXT": d / "FTL.TXT",
    }, extra=modules)
    out = t.lib_dir / f"freetype{LIB}"
    cfg = ROOT / "c" / "freetype"
    build_lib(
        t, "freetype", out,
        [*c_flags(t, "-O2", hidden=True), *FREETYPE_SOURCES, *file_hashes(cfg / n for n in FREETYPE_CONFIG)],
        lambda: c_lib(t, out, [d / "src" / s for s in FREETYPE_SOURCES], "-O2",
                      force_include=cfg / "ft_config.h", includes=[cfg, d / "include"], hidden=True),
    )

    # harfbuzz
    d = DEPS_DIR / "harfbuzz"
    unpack("harfbuzz", d, {"src/": d / "src", "COPYING": d / "COPYING"})
    out = t.lib_dir / f"harfbuzz{LIB}"
    defines = HARFBUZZ_DEFINES + ([] if t.msvc else ["HAVE_PTHREAD"])
    files = ("harfbuzz.cc", "hb-raster-draw.cc", "hb-raster-image.cc", "hb-raster-paint.cc")
    build_lib(
        t, "harfbuzz", out,
        [*c_flags(t, "-Os", cxx=True, hidden=True), *defines, *files],
        lambda: (print("deps: compiling harfbuzz (about 30-60 s)"),
                 c_lib(t, out, [d / "src" / f for f in files], "-Os", defines, cxx=True, hidden=True)),
    )


def test_assets():
    """Downloads NotoColorEmoji.ttf into testdata/fonts/ for standalone tests."""
    ver, want, _ = DEPS["noto-emoji-colrv1"]
    if not up_to_date("noto-emoji-colrv1", f"{ver}\n{want}", [EMOJI_FONT]):
        EMOJI_FONT.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(fetch("noto-emoji-colrv1"), EMOJI_FONT)
        write_stamp("noto-emoji-colrv1", f"{ver}\n{want}")


def packages():
    return sorted(
        p for p in ROOT.iterdir()
        if p.is_dir() and p.name not in ("deps", "build", "c", "testdata", "tools", ".git", ".github")
        and any(p.glob("*.odin"))
    )


def has_tests(p):
    return any(p.glob("*_test.odin"))


def test_defines():
    return [f"-define:GUI_TEST_ASSETS={TEST_ASSETS}"]


def parallel(jobs):
    t0 = time.monotonic()
    failed = []
    with ThreadPoolExecutor() as pool:
        futs = {pool.submit(fn): name for name, fn in jobs}
        for fut in as_completed(futs):
            name = futs[fut]
            err, out = fut.result()
            if err:
                failed.append((name, err, out))
                print(f"FAIL {name}: {err}", flush=True)
            else:
                print(f"ok   {name}", flush=True)
    if failed:
        for name, err, out in failed:
            print(f"\n=== {name} ({err}) ===\n{out}", file=sys.stderr)
        sys.exit(1)
    print(f"all {len(jobs)} jobs ok in {time.monotonic() - t0:.1f} s")


def main():
    args = sys.argv[1:]
    target = args.pop(0) if args else "check"
    mode = "debug"
    extra = []
    while args:
        a = args.pop(0)
        if a == "--":
            extra = args
            break
        if a == "asan":
            mode = "asan"
        else:
            die(f"unknown argument: {a}")

    if target == "clean-deps":
        if DEPS_DIR.exists():
            shutil.rmtree(DEPS_DIR)
        return
    if target == "deps":
        deps()
        test_assets()
        return
    if target not in ("check", "test"):
        die("usage: build.py [check|test|deps|clean-deps] [asan] [-- args]")

    deps()
    test_assets()
    defines = test_defines()

    if target == "check":
        pkgs = packages() + [ROOT / "c" / n for n in ("freetype", "harfbuzz")]
        def check(p):
            pkg_defs = defines if p.name == "backend" else []
            code, out = capture(["odin", "check", p, *COLLECTIONS, *pkg_defs, *VET, "-no-entry-point"])
            return (f"exit code {code}" if code != 0 else None), out
        parallel([(p.relative_to(ROOT).as_posix(), lambda p=p: check(p)) for p in pkgs])
        return

    if target == "test":
        build_dir = ROOT / "build"
        build_dir.mkdir(exist_ok=True)
        copy_runtime_dlls()
        san = ["-sanitize:address"] if mode == "asan" else []

        def run_test(p):
            bin_path = build_dir / f"test_{p.name}{EXE}"
            pkg_defs = defines if p.name == "backend" else []
            code, out = capture([
                "odin", "build", p, "-build-mode:test", f"-out:{bin_path}",
                *COLLECTIONS, *pkg_defs, "-debug", *VET, *san, *LINK, *extra,
            ])
            if code != 0:
                return f"build failed (exit {code})", out
            code, run_out = capture([bin_path], timeout=TEST_TIMEOUT_S)
            if code is None:
                return f"timed out after {TEST_TIMEOUT_S} s", out + run_out
            if code != 0:
                return f"exit code {code}", out + run_out
            return None, out + run_out

        def py_test():
            code, out = capture([sys.executable, "-m", "unittest", "-q", "buildlib_test"])
            return (f"exit code {code}" if code != 0 else None), out

        parallel([(p.relative_to(ROOT).as_posix(), lambda p=p: run_test(p)) for p in packages() if has_tests(p)]
                 + [("buildlib_test.py", py_test)])


if __name__ == "__main__":
    main()
