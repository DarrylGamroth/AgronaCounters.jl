#!/usr/bin/env python3
"""Validate the AgronaCounters requirements ledger and release gate."""

from __future__ import annotations

import argparse
import re
import sys
import tomllib
from pathlib import Path


ID_PATTERN = re.compile(r"^CTR-[A-Z0-9-]+-\d{3}$")
HEADING_PATTERN = re.compile(r"^### (CTR-[A-Z0-9-]+-\d{3})\b")
IMPLEMENTATION_STATES = {"planned", "partial", "implemented"}
EVIDENCE_STATES = {"missing", "partial", "validated"}
APPLICABILITY = {
    "mandatory",
    "selected_optional",
    "unselected_optional",
    "not_applicable",
}


def strings(row: dict, field: str) -> list[str]:
    value = row.get(field)
    if not isinstance(value, list) or not all(
        isinstance(item, str) and item for item in value
    ):
        return []
    return value


def local_path(root: Path, link: str) -> Path | None:
    if "://" in link:
        return None
    target = link.split("#", 1)[0]
    return root / target if target else None


def validate_link(errors: list[str], root: Path, subject: str, link: str) -> None:
    path = local_path(root, link)
    if path is not None and not path.exists():
        errors.append(f"{subject}: link does not exist: {link}")


def specification_ids(root: Path, paths: list[str], errors: list[str]) -> set[str]:
    ids: set[str] = set()
    for relative in paths:
        path = root / relative
        if not path.is_file():
            errors.append(f"missing specification: {relative}")
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            match = HEADING_PATTERN.match(line)
            if match:
                requirement_id = match.group(1)
                if requirement_id in ids:
                    errors.append(f"duplicate specification ID: {requirement_id}")
                ids.add(requirement_id)
    return ids


def validate_requirement(errors: list[str], root: Path, row: dict) -> str:
    requirement_id = row.get("id", "<missing>")
    if not isinstance(requirement_id, str) or not ID_PATTERN.fullmatch(
        requirement_id
    ):
        errors.append(f"invalid requirement ID: {requirement_id}")
        return str(requirement_id)

    for field in ("source", "parent_or_rationale", "owner", "applicability"):
        if not isinstance(row.get(field), str) or not row[field]:
            errors.append(f"{requirement_id}: missing {field}")

    if row.get("applicability") not in APPLICABILITY:
        errors.append(f"{requirement_id}: invalid applicability")
    if row.get("implementation_state") not in IMPLEMENTATION_STATES:
        errors.append(f"{requirement_id}: invalid implementation_state")
    if row.get("evidence_state") not in EVIDENCE_STATES:
        errors.append(f"{requirement_id}: invalid evidence_state")

    surfaces = set(strings(row, "claimed_surfaces"))
    obligations = set(strings(row, "closure_obligations"))
    implementation_links = strings(row, "implementation_links")
    evidence_links = strings(row, "evidence_links")
    gaps = strings(row, "remaining_gaps")

    active = row.get("applicability") in {"mandatory", "selected_optional"}
    if active and not surfaces:
        errors.append(f"{requirement_id}: no claimed surfaces")
    if active and not obligations:
        errors.append(f"{requirement_id}: no closure obligations")
    if row.get("implementation_state") == "implemented" and not implementation_links:
        errors.append(f"{requirement_id}: implemented without implementation links")
    if row.get("implementation_state") == "partial" and not gaps:
        errors.append(f"{requirement_id}: partial implementation without a gap")
    if row.get("evidence_state") == "partial" and not gaps:
        errors.append(f"{requirement_id}: partial evidence without a gap")

    if row.get("evidence_state") == "validated":
        verified_surfaces = set(strings(row, "verified_surfaces"))
        verified_obligations = set(strings(row, "verified_obligations"))
        if not evidence_links:
            errors.append(f"{requirement_id}: validated without evidence links")
        if surfaces - verified_surfaces:
            errors.append(f"{requirement_id}: validated with unverified surfaces")
        if obligations - verified_obligations:
            errors.append(f"{requirement_id}: validated with unverified obligations")
        if not row.get("verified_revision") or not row.get("verified_environment"):
            errors.append(f"{requirement_id}: validated without qualified evidence")

    if (
        active
        and row.get("implementation_state") == "implemented"
        and row.get("evidence_state") == "validated"
        and gaps
    ):
        errors.append(f"{requirement_id}: complete states conflict with gaps")

    for field in ("source",):
        link = row.get(field)
        if isinstance(link, str):
            validate_link(errors, root, requirement_id, link)
    for link in implementation_links + evidence_links:
        validate_link(errors, root, requirement_id, link)
    return requirement_id


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--ledger",
        type=Path,
        default=Path("docs/plans/counter_traceability.toml"),
    )
    parser.add_argument("--root", type=Path, default=Path("."))
    arguments = parser.parse_args()

    root = arguments.root.resolve()
    ledger_path = (
        arguments.ledger
        if arguments.ledger.is_absolute()
        else root / arguments.ledger
    )
    with ledger_path.open("rb") as stream:
        ledger = tomllib.load(stream)

    errors: list[str] = []
    if ledger.get("schema_version") != 1:
        errors.append("schema_version must be 1")
    if not ledger.get("specification_baseline"):
        errors.append("specification_baseline is required")

    spec_paths = strings(ledger, "specification_files")
    spec_ids = specification_ids(root, spec_paths, errors)

    rows = ledger.get("requirements", [])
    if not isinstance(rows, list):
        errors.append("requirements must be an array")
        rows = []
    requirements: dict[str, dict] = {}
    for row in rows:
        if not isinstance(row, dict):
            errors.append("requirement row must be a table")
            continue
        requirement_id = validate_requirement(errors, root, row)
        if requirement_id in requirements:
            errors.append(f"duplicate ledger ID: {requirement_id}")
        requirements[requirement_id] = row

    for requirement_id in sorted(spec_ids - requirements.keys()):
        errors.append(f"specification ID missing from ledger: {requirement_id}")
    for requirement_id in sorted(requirements.keys() - spec_ids):
        errors.append(f"ledger ID missing from specification: {requirement_id}")

    gates = ledger.get("gates", [])
    if not isinstance(gates, list):
        errors.append("gates must be an array")
        gates = []
    for gate in gates:
        gate_id = gate.get("id", "<missing>")
        requirement_ids = strings(gate, "requirements")
        for requirement_id in requirement_ids:
            if requirement_id not in requirements:
                errors.append(f"{gate_id}: unknown requirement {requirement_id}")
        if gate.get("state") == "complete":
            if not strings(gate, "acceptance_evidence"):
                errors.append(f"{gate_id}: complete without acceptance evidence")
            for requirement_id in requirement_ids:
                row = requirements.get(requirement_id, {})
                if (
                    row.get("implementation_state") != "implemented"
                    or row.get("evidence_state") != "validated"
                    or strings(row, "remaining_gaps")
                ):
                    errors.append(
                        f"{gate_id}: complete with incomplete {requirement_id}"
                    )

    if errors:
        for error in errors:
            print(f"ERROR: {error}")
        print(f"Traceability validation failed with {len(errors)} error(s).")
        return 1

    print(
        f"Traceability valid: {len(requirements)} requirements, "
        f"{len(gates)} release gate(s)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
