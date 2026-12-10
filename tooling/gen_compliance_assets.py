#!/usr/bin/env python3
"""Generate DeepOne's compliance integrity anchors.

Reads app/assets/legal/compliance.md and compliance.rules.json, computes their
SHA-256, writes app/assets/legal/manifest.json and the const anchors in
app/lib/legal/compliance_gen.dart. Refuses to write when the two sources
disagree: every red-line id under rules.domains[].redlines[] must appear in the
doc's "七、红线速查表" section, and the base disclaimer templates (T0–T7, T9)
must exist. T8 is a refusal script (R6), not a disclaimer, so it is not
required here and must never be attached as a footnote. That is what keeps the
prose and the machine rules from drifting apart.

    python3 tooling/gen_compliance_assets.py            # write
    python3 tooling/gen_compliance_assets.py --check    # verify only, exit 1 on drift

Paths come from this file's location (or --root), never the current directory.
Exit codes: 0 ok, 1 drift under --check, 2 bad input or structure.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

SCHEMA = 1
DOC_REL = "app/assets/legal/compliance.md"
RULES_REL = "app/assets/legal/compliance.rules.json"
MANIFEST_REL = "app/assets/legal/manifest.json"
GEN_REL = "app/lib/legal/compliance_gen.dart"

# Template ids the engine assumes exist. T8 is deliberately absent: the spec
# calls it a 话术 (a refusal script), not a disclaimer, so it lives in
# rules.refusals (R6) and must never be attached as a footnote.
REQUIRED_TEMPLATES = ["T0", "T1", "T2", "T3", "T4", "T5", "T6", "T7", "T9"]


class Fail(Exception):
    def __init__(self, code: int, message: str) -> None:
        super().__init__(message)
        self.code = code
        self.message = message


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Generate DeepOne compliance anchors.")
    parser.add_argument("--check", action="store_true", help="verify only; exit 1 on drift")
    parser.add_argument(
        "--root", type=Path, help="repo root (default: parent of this script's tooling/ dir)"
    )
    args = parser.parse_args(argv)
    try:
        _run(_root(args.root), args.check)
    except Fail as exc:
        print(f"gen_compliance_assets: {exc.message}", file=sys.stderr)
        return exc.code
    return 0


def _root(override: Path | None) -> Path:
    if override is not None:
        return override.resolve()
    here = Path(__file__).resolve()
    if here.parent.name != "tooling":
        raise Fail(2, f"cannot infer the repo root from {here}; pass --root=<repo>")
    return here.parent.parent


def _run(root: Path, check: bool) -> None:
    doc_bytes = _read_bytes(root, DOC_REL)
    rules_bytes = _read_bytes(root, RULES_REL)
    try:
        rules = json.loads(rules_bytes)
    except json.JSONDecodeError as exc:
        raise Fail(2, f"{RULES_REL} is not valid JSON: {exc}") from exc
    if not isinstance(rules, dict):
        raise Fail(2, f"{RULES_REL} must be a JSON object")
    version = rules.get("version")
    if not isinstance(version, str) or not version.strip():
        raise Fail(2, f'{RULES_REL} has no non-empty "version"')

    _validate(doc_bytes.decode("utf-8"), rules)

    doc_sha = hashlib.sha256(doc_bytes).hexdigest()
    rules_sha = hashlib.sha256(rules_bytes).hexdigest()
    manifest_text = _manifest_text(version, doc_sha, len(doc_bytes), rules_sha, len(rules_bytes))
    gen_text = _gen_text(version, doc_sha, len(doc_bytes), rules_sha, len(rules_bytes))

    if check:
        drift = [
            rel
            for rel, expected in ((MANIFEST_REL, manifest_text), (GEN_REL, gen_text))
            if not _same(root / rel, expected)
        ]
        if drift:
            raise Fail(1, f"out of date: {', '.join(drift)}; run without --check")
        print(f"OK  compliance {version}  doc {doc_sha[:12]}  rules {rules_sha[:12]}")
        return

    _write(root / MANIFEST_REL, manifest_text)
    _write(root / GEN_REL, gen_text)
    print(
        f"wrote compliance {version}  doc {doc_sha[:12]} ({len(doc_bytes)} B)  "
        f"rules {rules_sha[:12]} ({len(rules_bytes)} B)"
    )


# --- validation ------------------------------------------------------------


def _validate(doc: str, rules: dict) -> None:
    templates = rules.get("templates")
    if not isinstance(templates, dict):
        raise Fail(2, "rules.templates must be an object")
    for tid in REQUIRED_TEMPLATES:
        text = templates.get(tid)
        if not isinstance(text, str) or not text.strip():
            raise Fail(2, f'rules.templates has no non-empty "{tid}"')

    section = re.search(r"# 七、红线速查表([\s\S]*?)(?=# 八、|$)", doc)
    if section is None:
        raise Fail(2, 'compliance.md has no "七、红线速查表" section')
    md_ids = set(re.findall(r"^\|\s*([0-9A-Za-z]+)\s*\|", section.group(1), re.MULTILINE))

    domains = rules.get("domains")
    if not isinstance(domains, list):
        raise Fail(2, "rules.domains must be a list")
    missing: list[str] = []
    seen: set[str] = set()
    for domain in domains:
        if not isinstance(domain, dict):
            raise Fail(2, "rules.domains[] must be objects")
        redlines = domain.get("redlines")
        if redlines is None:
            continue
        if not isinstance(redlines, list):
            raise Fail(2, "rules.domains[].redlines must be a list")
        for line in redlines:
            if not isinstance(line, dict):
                raise Fail(2, "rules.domains[].redlines[] must be objects")
            raw_id = line.get("id")
            rid = "" if raw_id is None else str(raw_id)
            if not rid:
                raise Fail(2, 'a redline has no "id"')
            if rid in seen:
                raise Fail(2, f'duplicate redline id "{rid}"')
            seen.add(rid)
            action = line.get("action")
            if action not in ("block", "annotate", "redact"):
                raise Fail(2, f'redline "{rid}" has invalid action "{action or ""}"')
            if rid not in md_ids:
                missing.append(rid)
    if missing:
        raise Fail(
            2, f"red-line ids absent from compliance.md 七、红线速查表: {', '.join(missing)}"
        )


# --- rendering -------------------------------------------------------------


def _manifest_text(
    version: str, doc_sha: str, doc_bytes: int, rules_sha: str, rules_bytes: int
) -> str:
    manifest = {
        "schema": SCHEMA,
        "complianceVersion": version,
        "doc": {"file": "compliance.md", "sha256": doc_sha, "bytes": doc_bytes},
        "rules": {"file": "compliance.rules.json", "sha256": rules_sha, "bytes": rules_bytes},
    }
    return json.dumps(manifest, ensure_ascii=False, indent=2) + "\n"


def _gen_text(
    version: str, doc_sha: str, doc_bytes: int, rules_sha: str, rules_bytes: int
) -> str:
    return (
        "// GENERATED by tooling/gen_compliance_assets.py. Do not edit.\n"
        "// Source: app/assets/legal/{compliance.md, compliance.rules.json}\n"
        "// The app compares the loaded assets against these anchors and refuses\n"
        "// to answer on a mismatch; regenerate through the build, never by hand.\n"
        "\n"
        f"const String complianceVersion = '{_dart_string(version)}';\n"
        f"const String complianceDocSha256 = '{doc_sha}';\n"
        f"const String complianceRulesSha256 = '{rules_sha}';\n"
        f"const int complianceDocBytes = {doc_bytes};\n"
        f"const int complianceRulesBytes = {rules_bytes};\n"
    )


def _dart_string(value: str) -> str:
    return value.replace("\\", "\\\\").replace("'", "\\'").replace("$", "\\$")


# --- io --------------------------------------------------------------------


def _read_bytes(root: Path, rel: str) -> bytes:
    path = root / rel
    if not path.exists():
        raise Fail(2, f"missing {rel}")
    return path.read_bytes()


def _same(path: Path, expected: str) -> bool:
    try:
        return path.read_text(encoding="utf-8") == expected
    except FileNotFoundError:
        return False


def _write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(text)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
