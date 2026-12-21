"""Build helpers shared by moui's build.py and the apps that use moui (roch, mdview).
Python >= 3.10, stdlib only. Importing this module has no side effects.

Everything that depends on where a repository lives goes through a `Repo`: its root and its
DEPS table. Third-party code is downloaded into <root>/deps/cache, checked against its SHA-256,
unpacked into <root>/deps and compiled there; stamps (<root>/deps/<name>.stamp) skip work that
is already done.

Load it from an app with importlib (it is not on sys.path):
    spec = importlib.util.spec_from_file_location("moui_buildlib", GUI_DIR / "buildlib.py")
"""

import hashlib
import os
import platform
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

IS_WIN = sys.platform == "win32"
IS_MAC = sys.platform == "darwin"
IS_BSD = sys.platform.startswith(("freebsd", "openbsd", "netbsd"))
LIB = ".lib" if IS_WIN else ".a"
EXE = ".exe" if IS_WIN else ""

DOWNLOAD_ATTEMPTS = 4  # per file

# Android: minimum API level (Odin's lowest; pass it as -minimum-os-version) and the ABIs built:
# arm64-v8a for devices, x86_64 for the emulator. ABI: clang target without the API.
ANDROID_API = 29
ANDROID_ABIS = {"arm64-v8a": "aarch64-linux-android", "x86_64": "x86_64-linux-android"}


@dataclass(frozen=True)
class Repo:
    """A repository that builds third-party code: `deps` maps name -> (version, sha256, url with
    {v} = version). To bump a dep, change its version and empty its hash: the build stops and
    prints the new hash."""
    root: Path
    deps: dict

    @property
    def deps_dir(self):
        return self.root / "deps"

    @property
    def cache(self):
        return self.deps_dir / "cache"

    @property
    def lib_dir(self):
        """The host's C libraries (Android: lib_dir/android/<abi>)."""
        return self.deps_dir / "lib"

    def stamp(self, name):
        return self.deps_dir / f"{name}.stamp"


# ---- processes ----


def die(msg):
    print(f"error: {msg}", file=sys.stderr)
    sys.exit(1)


def run(cmd, **kw):
    """Runs `cmd` (cwd: `cwd`, else the current directory); exits with its code if it fails."""
    cmd = [str(c) for c in cmd]
    r = subprocess.run(cmd, **kw)
    if r.returncode != 0:
        print(f"error: exit code {r.returncode}: {subprocess.list2cmdline(cmd)}", file=sys.stderr)
        sys.exit(r.returncode if 0 < r.returncode < 256 else 1)


def capture(cmd, cwd=None, timeout=None, env=None):
    """Runs `cmd`: (exit code, stdout + stderr). The code is None if it ran past `timeout`
    seconds (then it is killed)."""
    try:
        r = subprocess.run([str(c) for c in cmd], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=timeout, env=env)
    except subprocess.TimeoutExpired as e:
        return None, (e.output or b"").decode(errors="replace")
    return r.returncode, r.stdout.decode(errors="replace")


def parallel(jobs):
    """Runs `jobs` ([(name, proc)]) on a thread pool, one per CPU. Each proc returns (error message or
    None, output). Prints one line per job and the output of failed ones; dies if any failed."""
    t0 = time.monotonic()
    failed = []
    with ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        futures = {pool.submit(fn): name for name, fn in jobs}
        for f in as_completed(futures):
            name = futures[f]
            err, out = f.result()
            if err:
                failed.append(name)
                sys.stdout.write(out if out.endswith("\n") or not out else out + "\n")
                print(f"FAIL {name}: {err}", flush=True)
            else:
                print(f"ok   {name} ({time.monotonic() - t0:.1f} s)", flush=True)
    if failed:
        die(f"{len(failed)} of {len(jobs)} failed: {', '.join(sorted(failed))}")
    print(f"all {len(jobs)} jobs ok in {time.monotonic() - t0:.1f} s")


def odin_root():
    r = subprocess.run(["odin", "root"], capture_output=True, text=True)
    if r.returncode != 0:
        die("odin not found on PATH")
    return Path(r.stdout.strip())


# ---- downloads ----


def fetch(repo, name):
    """Path of the verified download of `name` in the repo's deps/cache (downloaded if missing)."""
    version, sha, url = repo.deps[name]
    url = url.format(v=version)
    ext = next((e for e in (".tar.gz", ".tar.xz") if url.endswith(e)), Path(url).suffix)
    path = repo.cache / f"{name}-{version}{ext}"
    if not path.exists():
        repo.cache.mkdir(parents=True, exist_ok=True)
        print(f"deps: downloading {name} {version}")
        part = path.with_name(path.name + ".part")
        for attempt in range(DOWNLOAD_ATTEMPTS):
            try:
                with urllib.request.urlopen(url, timeout=60) as r, open(part, "wb") as f:
                    shutil.copyfileobj(r, f)
                break
            except OSError as e:  # also TLS/connection errors while reading the body
                if attempt == DOWNLOAD_ATTEMPTS - 1:
                    die(f"download of {name} failed: {e}")
                print(f"deps: download of {name} failed ({e}), retrying")
        part.rename(path)
    actual = hashlib.sha256(path.read_bytes()).hexdigest()
    if actual != sha:
        path.unlink()
        die(f"{name} {version}: sha256 is {actual}, expected {sha or '(none)'}. "
            "If this is a deliberate bump, put the new hash into DEPS.")
    return path


def extract(archive, members):
    """Writes the archive entries `members` ({path below the top dir: dest}) to their dest files.
    A path ending in "/" is a directory: every regular file below it goes below its dest; ""
    is the whole tree. Only these regular files are written, so the archive cannot place
    anything elsewhere."""
    todo = dict(members)
    dirs = {k: v for k, v in members.items() if k == "" or k.endswith("/")}
    found = set()
    with tarfile.open(archive, "r:*") as tar:
        for m in tar:
            rel = m.name.split("/", 1)[1] if "/" in m.name else ""
            if not m.isfile():
                continue
            if rel in todo and rel not in dirs:
                dest = todo.pop(rel)
            else:
                top = next((k for k in dirs if rel.startswith(k)), None)
                parts = rel[len(top or ""):].split("/")
                if top is None or any(p in ("", ".", "..") for p in parts):
                    continue
                found.add(top)
                dest = dirs[top].joinpath(*parts)
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(tar.extractfile(m).read())
    missing = [k for k in todo if k not in dirs or k not in found]
    if missing:
        die(f"{archive.name}: missing {', '.join(missing)}")


# ---- stamps ----


def up_to_date(repo, stamp, key, outputs):
    f = repo.stamp(stamp)
    return f.exists() and f.read_text() == key and all(p.exists() for p in outputs)


def write_stamp(repo, stamp, key):
    repo.deps_dir.mkdir(parents=True, exist_ok=True)
    repo.stamp(stamp).write_text(key)


def file_hashes(paths):
    return [hashlib.sha256(p.read_bytes()).hexdigest() for p in paths]


def dep_key(repo, name, *extra):
    version, sha, _ = repo.deps[name]
    return "\n".join([version, sha, sys.platform, platform.machine(), *map(str, extra)])


def unpack(repo, name, dest, members, patch=None, extra=()):
    """Unpacks the download of `name` (extract's `members`) unless the stamp <name>.src says it
    is there; `dest` is emptied first, so whatever was built inside it gets rebuilt."""
    key = dep_key(repo, name, *extra)
    if up_to_date(repo, f"{name}.src", key, [dest]):
        return
    shutil.rmtree(dest, ignore_errors=True)
    extract(fetch(repo, name), members)
    if patch:
        patch()
    write_stamp(repo, f"{name}.src", key)


# ---- targets ----


@dataclass(frozen=True)
class Target:
    """Where and how the C libraries are built: the host, or one Android ABI."""
    name: str  # "host" or "android-<abi>" (stamp names)
    cc: tuple  # C compiler command (with the target flags)
    cxx: tuple
    ar: str
    msvc: bool  # cl/lib instead of cc/ar
    lib_dir: Path  # the repo's C libraries for this target
    clay_dir: str  # Clay's library dir below deps/clay, as clay.odin imports it
    abi: str = ""  # Android ABI ("" for the host)

    @property
    def lib(self):
        return ".lib" if self.msvc else ".a"


def clay_lib_dir():
    """Library path that upstream's clay.odin imports for this OS (relative to it)."""
    if IS_WIN:
        return "windows"
    if IS_MAC:
        return "macos-arm64" if platform.machine() == "arm64" else "macos"
    if IS_BSD:
        return "bsd"  # added by moui's patch_clay
    return "linux"


def host_target(repo):
    if IS_WIN:
        if not shutil.which("cl"):
            die("cl not found: run from the 'x64 Native Tools Command Prompt' for Visual Studio")
        return Target("host", ("cl",), ("cl",), "lib", True, repo.lib_dir, "windows")
    cc = tuple(shlex.split(os.environ.get("CC", "cc")))
    cxx = tuple(shlex.split(os.environ.get("CXX", "c++")))
    return Target("host", cc, cxx, os.environ.get("AR", "ar"), False, repo.lib_dir, clay_lib_dir())


def android_sdk():
    """The Android SDK: ODIN_ANDROID_SDK, ANDROID_HOME, ANDROID_SDK_ROOT, else Android Studio's
    default location."""
    for var in ("ODIN_ANDROID_SDK", "ANDROID_HOME", "ANDROID_SDK_ROOT"):
        if os.environ.get(var):
            return Path(os.environ[var])
    if IS_WIN:
        return Path(os.environ.get("LOCALAPPDATA", "")) / "Android" / "Sdk"
    return Path.home() / ("Library/Android/sdk" if IS_MAC else "Android/Sdk")


def android_ndk():
    """The NDK: ODIN_ANDROID_NDK, ANDROID_NDK_HOME, ANDROID_NDK_ROOT, else the newest one in the
    SDK's ndk/ directory."""
    for var in ("ODIN_ANDROID_NDK", "ANDROID_NDK_HOME", "ANDROID_NDK_ROOT"):
        if os.environ.get(var):
            return Path(os.environ[var])
    ndks = [p for p in (android_sdk() / "ndk").glob("*") if (p / "toolchains").is_dir()]
    if not ndks:
        die(f"no Android NDK in {android_sdk() / 'ndk'}: install one (sdkmanager 'ndk;<version>') "
            "or set ODIN_ANDROID_NDK")
    return max(ndks, key=lambda p: [int(x) for x in p.name.split(".") if x.isdigit()])


def android_target(repo, abi):
    host = {"win32": "windows-x86_64", "darwin": "darwin-x86_64"}.get(sys.platform, "linux-x86_64")
    bin_ = android_ndk() / "toolchains" / "llvm" / "prebuilt" / host / "bin"
    if not (bin_ / f"clang{EXE}").exists():
        die(f"{bin_ / f'clang{EXE}'} not found: is {android_ndk()} an NDK?")
    tgt = f"--target={ANDROID_ABIS[abi]}{ANDROID_API}"
    return Target(f"android-{abi}", (str(bin_ / f"clang{EXE}"), tgt), (str(bin_ / f"clang++{EXE}"), tgt),
                  str(bin_ / f"llvm-ar{EXE}"), False, repo.lib_dir / "android" / abi, f"android/{abi}", abi)


# ---- building ----


def c_flags(t, opt, cxx=False, hidden=False):
    """Compiler and flags of c_lib (part of the deps' stamp keys: changing them rebuilds).
    Third-party code: warnings off."""
    if t.msvc:
        cmd = ["cl", "/nologo", "/c", "/MT", "/W0", "/O1" if opt == "-Os" else "/O2"]
        if cxx:
            cmd += ["/std:c++17", "/EHs-c-", "/GR-", "/bigobj", "/utf-8"]
        return cmd
    cmd = [*(t.cxx if cxx else t.cc), "-c", opt, "-fPIC", "-w"]
    if cxx:
        cmd += ["-std=c++17", "-fno-exceptions", "-fno-rtti", "-fno-threadsafe-statics"]
    if hidden:
        cmd.append("-fvisibility=hidden")
    return cmd


def c_lib(t, out, srcs, opt, defines=(), force_include=None, includes=(), cxx=False, hidden=False):
    """Compiles C files (`cxx`: C++ without exceptions, RTTI or the C++ runtime's static-init
    guards) for target `t` into the static library `out`. `srcs`: one path or a list; file names
    must differ. `hidden`: the symbols are not exported from the binary that links the library
    (ELF/Mach-O), so a shared library loading another copy of the same library (e.g. a system
    FreeType pulled in by some other library) won't bind to ours."""
    srcs = [srcs] if isinstance(srcs, Path) else list(srcs)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.unlink(missing_ok=True)
    tmp = out.with_name(out.stem + "-obj")
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir()
    objs = []
    for src in srcs:
        obj = tmp / (src.stem + (".obj" if t.msvc else ".o"))
        objs.append(obj)
        cmd = c_flags(t, opt, cxx, hidden)
        if t.msvc:
            cmd.append(f"/Fo{obj}")
            cmd += [f"/D{d}" for d in defines]
            cmd += [f"/I{i}" for i in includes]
            if force_include:
                cmd.append(f"/FI{force_include}")
        else:
            cmd += ["-o", obj]
            cmd += [f"-D{d}" for d in defines]
            cmd += [f"-I{i}" for i in includes]
            if force_include:
                cmd += ["-include", force_include]
        run(cmd + [src])
    run([t.ar, "/nologo", f"/OUT:{out}", *objs] if t.msvc else [t.ar, "rcs", out, *objs])
    shutil.rmtree(tmp)


def build_lib(repo, t, name, out, key_parts, build):
    """Runs `build` unless the stamp <name>.<target> matches (key: version + `key_parts`)."""
    key = dep_key(repo, name, t.name, *key_parts)
    if up_to_date(repo, f"{name}.{t.name}", key, [out]):
        return
    build()
    write_stamp(repo, f"{name}.{t.name}", key)
