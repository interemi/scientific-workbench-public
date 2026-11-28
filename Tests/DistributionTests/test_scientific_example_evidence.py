import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script"))
from check_scientific_known_answers import check_manifest, check_signed_fits_scale


class ScientificExampleEvidenceTests(unittest.TestCase):
    def test_validate_missing_and_reversed_reported_fits_scales(self):
        header = {"CDELT1": -1 / 3600, "CDELT2": 1 / 3600}
        self.assertEqual(check_signed_fits_scale(header), list(header.values()))
        for key, scale in header.items():
            with self.subTest(key=key):
                with self.assertRaisesRegex(ValueError, key):
                    check_signed_fits_scale({other: header[other] for other in header if other != key})
                with self.assertRaisesRegex(ValueError, key):
                    check_signed_fits_scale({**header, key: -scale})

    def test_hash_match_cannot_hide_a_wrong_manifest_path_or_size(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            artifact = root / "synthetic.csv"
            artifact.write_bytes(b"flux\n1.2\n")
            record = {
                "path": str(artifact),
                "exists": True,
                "size_bytes": artifact.stat().st_size,
                "sha256": hashlib.sha256(artifact.read_bytes()).hexdigest(),
            }
            manifest = root / "manifest.json"

            def write(output):
                manifest.write_text(json.dumps({"inputs": [], "outputs": [output]}), encoding="utf-8")

            write(record)
            check_manifest(manifest, [], [artifact])
            write({**record, "path": str(root / "different.csv")})
            with self.assertRaisesRegex(ValueError, "manifest output path differs"):
                check_manifest(manifest, [], [artifact])
            write({key: value for key, value in record.items() if key != "path"})
            with self.assertRaisesRegex(ValueError, "manifest output path differs"):
                check_manifest(manifest, [], [artifact])
            write({**record, "size_bytes": 1})
            with self.assertRaisesRegex(ValueError, "manifest output size differs"):
                check_manifest(manifest, [], [artifact])
            write({key: value for key, value in record.items() if key != "size_bytes"})
            with self.assertRaisesRegex(ValueError, "manifest output size differs"):
                check_manifest(manifest, [], [artifact])
            self.assertEqual(artifact.read_bytes(), b"flux\n1.2\n")
