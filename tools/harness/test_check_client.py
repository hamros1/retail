import tempfile
import unittest
from pathlib import Path

from tools.check_client import TARGET, check_client


class InstallTest(unittest.TestCase):
    def setUp(self):
        install = tempfile.TemporaryDirectory()
        self.addCleanup(install.cleanup)
        self.root = Path(install.name)
        self.exe = self.root / "_retail_/Wow.exe"
        self.archive = self.root / "Data/data/data.000"
        for path in (self.exe, self.archive):
            path.parent.mkdir(parents=True)
            path.touch()
        self.exe.write_bytes(b"MZ" + f"ProductVersion\0Version {TARGET}\0".encode("utf-16le"))
        self.info = self.root / ".build.info"
        self.info.write_text("Version!STRING:0|Active!DEC:1|Product!STRING:0\n"
                             "1.15.0.0|1|wow_classic_era\n"
                             "12.1.7.71138|0|wow\n"
                             f"{TARGET}|1|wow\n")

    def test_select_active_retail(self):
        for path in (self.root, self.exe.parent, self.exe):
            self.assertEqual(check_client(path), self.root)

    def test_other_patch_build(self):
        self.info.write_text(self.info.read_text().replace(TARGET, "12.1.7.71319"))
        with self.assertRaisesRegex(ValueError, "71319"):
            check_client(self.root)

    def test_stale_executable(self):
        self.exe.write_bytes(b"MZ" + "ProductVersion\0Version 12.1.7.71423\0".encode("utf-16le"))
        with self.assertRaisesRegex(ValueError, "Wow.exe"):
            check_client(self.root)

    def test_missing_data(self):
        self.archive.unlink()
        with self.assertRaisesRegex(ValueError, "CASC"):
            check_client(self.root)
