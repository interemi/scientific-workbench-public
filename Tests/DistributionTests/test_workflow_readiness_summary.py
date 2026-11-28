from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "script"))
import check_workflow_requirements as validator


class WorkflowReadinessSummaryTests(unittest.TestCase):
    def test_each_summary_validates_its_total_and_accepts_zero(self):
        counts = dict.fromkeys(validator.APP_READINESS_LABELS, 0)
        counts["app_ready"] = 55
        labels = (
            "55 `app_ready`, 0 `app_ready_partial`, 0 `blocked_optional`, "
            "0 `cli_only`, and 0 `not_applicable_to_app`."
        )
        summaries = {
            validator.README_DOC: "The {total} catalogued routes have different readiness levels: ",
            validator.CAPABILITY_MATRIX_DOC: "Of the {total} rows, ",
            validator.PRODUCT_ROADMAP_DOC: (
                "[capability setup matrix](CAPABILITY_SETUP_MATRIX.md) currently classifies {total}\n"
                "user-facing routes as "
            ),
        }
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for real_path, opening in summaries.items():
                with self.subTest(document=real_path.name):
                    path = root / real_path.name
                    with patch.object(validator, "ROOT", root), patch.object(
                        validator, "READINESS_SUMMARY_STARTS", {path: validator.READINESS_SUMMARY_STARTS[real_path]}
                    ):
                        path.write_text(opening.format(total=55) + labels, encoding="utf-8")
                        validator.check_readiness_summary(path, counts)
                        path.write_text(opening.format(total=54) + labels, encoding="utf-8")
                        with self.assertRaisesRegex(SystemExit, "readiness total.*54.*55"):
                            validator.check_readiness_summary(path, counts)
                        path.write_text(opening.format(total=55) + labels.replace("0 `cli_only`", "1 `cli_only`"),
                                        encoding="utf-8")
                        with self.assertRaisesRegex(SystemExit, "readiness counts"):
                            validator.check_readiness_summary(path, counts)
