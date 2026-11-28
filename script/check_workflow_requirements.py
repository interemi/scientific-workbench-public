#!/usr/bin/env python3
"""Verify that the public workflow requirements match the canonical registry."""

from __future__ import annotations

import argparse
import importlib.util
import re
import sys
from collections import Counter
from pathlib import Path

from check_distribution_snapshot import ROOTS
from resolve_skill_registry_evidence import resolve_registry_evidence


ROOT = Path(__file__).resolve().parents[1]
REGISTRY_HELPER = (
    ROOT
    / "skills/scientific-data-maintainer/fixtures/_internal/public_surface_registry.py"
)
MOTHER_REGISTRY = ROOT / "skills/scientific-data-analysis/public_surface_registry.yaml"
REQUIREMENTS_DOC = ROOT / "docs/WORKFLOW_REQUIREMENTS.md"
CAPABILITY_MATRIX_DOC = ROOT / "docs/CAPABILITY_SETUP_MATRIX.md"
CAPABILITY_CATALOG_DOC = ROOT / "docs/SKILLS_AND_CAPABILITIES.md"
CAPABILITY_EVIDENCE_DOC = ROOT / "docs/CAPABILITY_VALIDATION_EVIDENCE.md"
APP_CAPABILITY_MODEL = ROOT / "Sources/ScientificWorkbench/Models/CapabilityEntry.swift"
README_DOC = ROOT / "README.md"
PRODUCT_ROADMAP_DOC = ROOT / "docs/PRODUCT_IMPROVEMENT_ROADMAP.md"
CATALOG_START = "<!-- BEGIN GENERATED CAPABILITY CATALOG -->"
CATALOG_END = "<!-- END GENERATED CAPABILITY CATALOG -->"
CATALOG_SECTIONS = {
    "core / routing": "Core and routing",
    "astronomy observational": "Observational astronomy",
    "documents + reporting": "Documents and reporting",
    "notebooks + cross-domain": "Notebooks and cross-domain data",
}

EXPECTED_BLOCKS = {
    "core / routing": 5,
    "astronomy observational": 24,
    "documents + reporting": 14,
    "notebooks + cross-domain": 12,
}
EXPECTED_SUPPORT = {"stable": 36, "narrow": 11, "optional": 6, "platform_bound": 2}
EXPECTED_PLATFORMS = {"portable": 44, "macos": 6, "datanalysis": 5}
EXPECTED_DATANALYSIS = {True: 14, False: 41}
EXPECTED_SMOKE = {"core": 16, "full": 10, "none": 29}
ROLE_BY_BLOCK = {
    "core / routing": "scientific-data-analysis",
    "astronomy observational": "scientific-data-astro",
    "documents + reporting": "scientific-data-documents",
    "notebooks + cross-domain": "scientific-data-notebooks",
}
ROLE_EXCEPTIONS = {
    "external_astro_tools_preflight": "scientific-data-astro",
    "spectra_ascii_coursework_workbench": "scientific-data-astro",
    "catalog_workbench.crossmatch-sky": "scientific-data-analysis",
}
APP_READINESS_SETS = {
    "blockedOptionalCapabilityIDs": "blocked_optional",
    "cliOnlyCapabilityIDs": "cli_only",
    "notApplicableCapabilityIDs": "not_applicable_to_app",
    "appReadyPartialCapabilityIDs": "app_ready_partial",
}
APP_READINESS_LABELS = {"app_ready", *APP_READINESS_SETS.values()}
READINESS_SUMMARY_STARTS = {
    README_DOC: r"^The (\d+) catalogued routes have different readiness levels:",
    CAPABILITY_MATRIX_DOC: r"\bOf the (\d+) rows,",
    PRODUCT_ROADMAP_DOC: r"\[capability setup matrix\]\(CAPABILITY_SETUP_MATRIX\.md\) currently classifies (\d+)\s+user-facing routes as",
}


def fail(message: str) -> None:
    raise SystemExit(f"workflow requirements check failed: {message}")


def load_registry_helper():
    if not REGISTRY_HELPER.is_file():
        fail(f"missing registry helper: {REGISTRY_HELPER.relative_to(ROOT)}")
    spec = importlib.util.spec_from_file_location("scientific_workbench_registry", REGISTRY_HELPER)
    if spec is None or spec.loader is None:
        fail("could not load the registry helper")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_registry() -> list[dict]:
    module = load_registry_helper()
    family = ROOT / "skills"
    fingerprints = set()
    entries = module.load_public_surface_registry(MOTHER_REGISTRY, family_root=family)
    for name in sorted(ROOTS):
        stub = family / name / "public_surface_registry.yaml"
        evidence = resolve_registry_evidence(family, stub)
        terminal = family / evidence["skill_registry_relative_path"]
        version = module.declared_registry_schema_version(terminal.read_text(encoding="utf-8"), terminal)
        require_equal(f"{name} explicit bundled registry schema", version, module.REGISTRY_SCHEMA_VERSION)
        require_equal(f"{name} registry entries", module.load_public_surface_registry(stub, family_root=family), entries)
        fingerprints.add(evidence["skill_registry_sha256"])
    require_equal("bundled canonical registry fingerprint count", len(fingerprints), 1)
    return entries


def require_equal(label: str, actual: object, expected: object) -> None:
    if actual != expected:
        fail(f"{label} is {actual!r}; expected {expected!r}")


def check_readiness_summary(path: Path, expected: dict[str, int]) -> None:
    if not path.is_file():
        fail(f"missing readiness summary document: {path.relative_to(ROOT)}")
    document = path.read_text(encoding="utf-8")
    summary_start = re.search(READINESS_SUMMARY_STARTS[path], document, re.MULTILINE)
    if summary_start is None:
        fail(f"missing readiness summary in {path.relative_to(ROOT)}")
    require_equal(f"readiness total in {path.relative_to(ROOT)}", int(summary_start[1]), sum(expected.values()))
    counts_sentence = document[summary_start.end():].partition(".")[0]
    matches = re.findall(
        r"\b(\d+)(?:\s+are)?\s+`(app_ready|app_ready_partial|blocked_optional|cli_only|not_applicable_to_app)`",
        counts_sentence,
    )
    if len(matches) != len(APP_READINESS_LABELS):
        fail(f"readiness counts are missing or duplicated in {path.relative_to(ROOT)}")
    actual = {label: int(count) for count, label in matches}
    require_equal(f"readiness counts in {path.relative_to(ROOT)}", actual, expected)


def render_catalog(document: str, entries: list[dict]) -> str:
    before, start, remaining = document.partition(CATALOG_START)
    _, end, after = remaining.partition(CATALOG_END)
    if not start or not end or document.count(CATALOG_START) != 1 or document.count(CATALOG_END) != 1:
        fail("the public capability catalog needs one pair of ordered generation markers")

    grouped = {block: [] for block in CATALOG_SECTIONS}
    for entry in entries:
        if entry["kind"] == "maintainer_only":
            continue
        block = entry["visible_block"]
        if block not in grouped:
            fail(f"unknown public catalog group for {entry['id']}: {block}")
        description = entry["short_description"].strip()
        if not description or len(description.splitlines()) != 1:
            fail(f"the public catalog description for {entry['id']} must be one non-empty line")
        description = description.replace("|", r"\|")
        grouped[block].append(f"| `{entry['id']}` | {description} |")

    sections = []
    for block, title in CATALOG_SECTIONS.items():
        rows = grouped[block]
        count_label = "capability" if len(rows) == 1 else "capabilities"
        sections.append("\n".join([
            f"## {title}: {len(rows)} {count_label}",
            "", "| Capability | What it is for |", "| --- | --- |", *rows,
        ]))
    return before + start + "\n\n" + "\n\n".join(sections) + "\n\n" + end + after


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--render-catalog", action="store_true", help="Print the regenerated catalog to standard output.")
    args = parser.parse_args(argv)
    entries = load_registry()
    catalog = CAPABILITY_CATALOG_DOC.read_text(encoding="utf-8")
    regenerated = render_catalog(catalog, entries)
    if args.render_catalog:
        print(regenerated, end="")
        return 0
    if regenerated != catalog:
        fail("the public capability catalog differs from the registry. Regenerate it with --render-catalog.")

    user_entries = [entry for entry in entries if entry.get("kind") != "maintainer_only"]
    maintainer_entries = [entry for entry in entries if entry.get("kind") == "maintainer_only"]

    require_equal("total entry count", len(entries), 61)
    require_equal("user-facing entry count", len(user_entries), 55)
    require_equal("maintainer-only entry count", len(maintainer_entries), 6)
    require_equal(
        "workflow-family counts",
        dict(Counter(entry.get("visible_block") for entry in user_entries)),
        EXPECTED_BLOCKS,
    )
    require_equal(
        "support-level counts",
        dict(Counter(entry.get("support_level") for entry in user_entries)),
        EXPECTED_SUPPORT,
    )
    require_equal(
        "platform counts",
        dict(Counter(entry.get("platform") for entry in user_entries)),
        EXPECTED_PLATFORMS,
    )
    require_equal(
        "datanalysis requirement counts",
        dict(Counter(entry.get("requires_datanalysis") for entry in user_entries)),
        EXPECTED_DATANALYSIS,
    )
    require_equal(
        "smoke-tier counts",
        dict(Counter(entry.get("smoke_tier") for entry in user_entries)),
        EXPECTED_SMOKE,
    )

    if not REQUIREMENTS_DOC.is_file():
        fail("docs/WORKFLOW_REQUIREMENTS.md is missing")
    document = REQUIREMENTS_DOC.read_text(encoding="utf-8")
    required_fragments = {
        "total": "The canonical registry contains 61 entries:",
        "user count": "| User-facing capabilities | 55 |",
        "maintainer count": "| Maintainer-only gates | 6 |",
        "workflow counts": "| Observational astronomy | 24 |",
        "support counts": "36 stable, 11 narrow, 6 optional, 2 platform-bound",
        "platform counts": "44 portable, 6 macOS, 5 datanalysis",
        "datanalysis counts": "14 true, 41 false",
        "smoke counts": "16 core, 10 full, 29 none",
    }
    for label, fragment in required_fragments.items():
        if fragment not in document:
            fail(f"the requirements document is missing the current {label}: {fragment!r}")

    if not CAPABILITY_MATRIX_DOC.is_file():
        fail("docs/CAPABILITY_SETUP_MATRIX.md is missing")
    matrix_document = CAPABILITY_MATRIX_DOC.read_text(encoding="utf-8")
    matrix_ids = re.findall(r"^\| `([^`]+)` \|", matrix_document, re.MULTILINE)
    if len(matrix_ids) != len(set(matrix_ids)):
        fail("the capability setup matrix has duplicate IDs")
    require_equal("capability setup matrix IDs", set(matrix_ids), {e["id"] for e in user_entries})
    matrix_preflight = dict(re.findall(
        r"^\| `([^`]+)` \| [^|]+ \| `(none|inline|explicit)` \|",
        matrix_document,
        re.MULTILINE,
    ))
    require_equal(
        "per-capability registry preflight modes",
        matrix_preflight,
        {entry["id"]: entry["preflight_mode"] for entry in user_entries},
    )
    if not APP_CAPABILITY_MODEL.is_file():
        fail("Sources/ScientificWorkbench/Models/CapabilityEntry.swift is missing")
    app_model = APP_CAPABILITY_MODEL.read_text(encoding="utf-8")
    expected_readiness = {entry["id"]: "app_ready" for entry in user_entries}
    for set_name, readiness in APP_READINESS_SETS.items():
        match = re.search(
            rf"private static let {set_name}: Set<String> = \[(.*?)\]",
            app_model,
            re.DOTALL,
        )
        if match is None:
            fail(f"could not locate Swift app-readiness set: {set_name}")
        for capability_id in re.findall(r'"([^"]+)"', match.group(1)):
            if capability_id not in expected_readiness:
                fail(f"unknown ID in Swift app-readiness set: {capability_id}")
            if expected_readiness[capability_id] != "app_ready":
                fail(f"overlapping Swift app-readiness sets: {capability_id}")
            expected_readiness[capability_id] = readiness
    matrix_readiness = {}
    for capability_id, access_cell in re.findall(
        r"^\| `([^`]+)` \| ([^|]+) \|", matrix_document, re.MULTILINE
    ):
        if "; " not in access_cell:
            fail(f"missing app-readiness label in capability matrix: {capability_id}")
        matrix_readiness[capability_id] = access_cell.rsplit("; ", 1)[-1]
    require_equal("per-capability app-readiness labels", matrix_readiness, expected_readiness)
    counts = Counter(expected_readiness.values())
    readiness_counts = {label: counts[label] for label in sorted(APP_READINESS_LABELS)}
    for path in (CAPABILITY_MATRIX_DOC, README_DOC, PRODUCT_ROADMAP_DOC):
        check_readiness_summary(path, readiness_counts)
    for entry in user_entries:
        capability_id = entry["id"]
        expected_stem = capability_id.split(".", 1)[0]
        if Path(entry["script"]).stem != expected_stem:
            fail(f"CLI script stem differs from capability ID: {capability_id}")
        owner = ROLE_EXCEPTIONS.get(capability_id, ROLE_BY_BLOCK[entry["visible_block"]])
        if not (ROOT / "skills" / owner / entry["script"]).is_file():
            fail(f"the documented CLI owner lacks the script for {capability_id}: {owner}")

    if not CAPABILITY_EVIDENCE_DOC.is_file():
        fail("docs/CAPABILITY_VALIDATION_EVIDENCE.md is missing")
    evidence_document = CAPABILITY_EVIDENCE_DOC.read_text(encoding="utf-8")
    rows = re.findall(r"^\| `([^`]+)` \| (Core smoke covered|Full smoke covered|No smoke;)[^|]*\|", evidence_document, re.MULTILINE)
    actual_tiers = {}
    for capability_id, label in rows:
        if capability_id in actual_tiers:
            fail(f"duplicate capability evidence row: {capability_id}")
        actual_tiers[capability_id] = {
            "Core smoke covered": "core",
            "Full smoke covered": "full",
            "No smoke;": "none",
        }[label]
    expected_tiers = {entry["id"]: entry["smoke_tier"] for entry in user_entries}
    require_equal("per-capability evidence tiers", actual_tiers, expected_tiers)

    print("Scientific Workbench workflow requirements match the canonical registry.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
