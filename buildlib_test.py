"""Tests of buildlib.py: python3 -m unittest buildlib_test (run by ./build.py test)."""

import hashlib
import io
import shutil
import tarfile
import tempfile
import unittest
from pathlib import Path

import buildlib as bl


def make_tar(path, files):
    """A .tar.gz with `files` ({name: bytes}) below a top directory, like release tarballs."""
    with tarfile.open(path, "w:gz") as tar:
        for name, data in files.items():
            info = tarfile.TarInfo(f"pkg-1.0/{name}")
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))


class BuildlibTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.tar = self.tmp / "src" / "pkg-1.0.tar.gz"
        self.tar.parent.mkdir()
        make_tar(self.tar, {"a.c": b"int a(void) { return 1; }\n", "inc/b.h": b"#define B 2\n",
                            "skip.txt": b"x"})
        sha = hashlib.sha256(self.tar.read_bytes()).hexdigest()
        self.repo = bl.Repo(self.tmp / "repo", {"pkg": ("1.0", sha, self.tar.as_uri().replace("1.0", "{v}"))})

    def test_fetch_verifies_and_caches(self):
        p = bl.fetch(self.repo, "pkg")
        self.assertEqual(p, self.repo.cache / "pkg-1.0.tar.gz")
        self.tar.unlink()  # cached: no second download
        self.assertEqual(bl.fetch(self.repo, "pkg"), p)

    def test_fetch_rejects_wrong_hash(self):
        bad = bl.Repo(self.repo.root, {"pkg": ("1.0", "0" * 64, self.repo.deps["pkg"][2])})
        with self.assertRaises(SystemExit):
            bl.fetch(bad, "pkg")
        self.assertFalse((bad.cache / "pkg-1.0.tar.gz").exists())

    def test_extract_only_members(self):
        d = self.tmp / "out"
        bl.extract(self.tar, {"a.c": d / "a.c", "inc/": d / "include"})
        self.assertEqual(sorted(p.relative_to(d).as_posix() for p in d.rglob("*") if p.is_file()),
                         ["a.c", "include/b.h"])

    def test_extract_missing_member_dies(self):
        with self.assertRaises(SystemExit):
            bl.extract(self.tar, {"nope.c": self.tmp / "nope.c"})

    def test_unpack_stamps(self):
        d = self.repo.deps_dir / "pkg"
        calls = []
        bl.unpack(self.repo, "pkg", d, {"": d}, patch=lambda: calls.append(1))
        bl.unpack(self.repo, "pkg", d, {"": d}, patch=lambda: calls.append(1))
        self.assertEqual(calls, [1])  # second run: up to date
        bl.unpack(self.repo, "pkg", d, {"": d}, patch=lambda: calls.append(1), extra=("v2",))
        self.assertEqual(calls, [1, 1])  # key changed: unpacked again

    def test_c_flags_warnings_off(self):
        gcc = bl.Target("host", ("cc",), ("c++",), "ar", False, Path("lib"), "linux")
        msvc = bl.Target("host", ("cl",), ("cl",), "lib", True, Path("lib"), "windows")
        self.assertIn("-w", bl.c_flags(gcc, "-O2"))
        self.assertIn("-std=c++17", bl.c_flags(gcc, "-O2", cxx=True))
        self.assertIn("/W0", bl.c_flags(msvc, "-O2"))
        self.assertIn("/O1", bl.c_flags(msvc, "-Os"))

    @unittest.skipIf(bl.IS_WIN or not shutil.which("cc"), "needs cc")
    def test_build_lib_compiles_once(self):
        d = self.repo.deps_dir / "pkg"
        bl.unpack(self.repo, "pkg", d, {"": d})
        t = bl.host_target(self.repo)
        out = t.lib_dir / f"pkg{t.lib}"
        calls = []

        def build():
            calls.append(1)
            bl.c_lib(t, out, [d / "a.c"], "-O2", includes=[d / "inc"])

        bl.build_lib(self.repo, t, "pkg", out, [], build)
        bl.build_lib(self.repo, t, "pkg", out, [], build)
        self.assertTrue(out.exists())
        self.assertEqual(calls, [1])


if __name__ == "__main__":
    unittest.main()
