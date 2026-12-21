"""List protocol entry points that need manual review.

This is a literal-reference inventory. It does not certify an implementation,
a platform, or an official client version. Run from any working directory.
"""
from collections import defaultdict
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
FAMILIES = {
    "InternalLinkType": "internalLinkType",
    "MessageContent": "message",
    "InputMessageContent": "inputMessage",
    "InlineKeyboardButtonType": "inlineKeyboardButtonType",
    "KeyboardButtonType": "keyboardButtonType",
    "AuthorizationState": "authorizationState",
    "Update": "update",
}
LITERAL = re.compile(r"""['"]([A-Za-z][A-Za-z0-9_]*)['"]""")


def inventory():
    schema = json.loads((ROOT / "tool/tdlib_schema.json").read_text(encoding="utf-8"))
    refs = defaultdict(set)
    for path in sorted((ROOT / "lib").rglob("*.dart")):
        if "l10n" in path.parts:
            continue
        source = path.read_text(encoding="utf-8")
        for key in set(LITERAL.findall(source)):
            if key in schema["constructors"]:
                refs[key].add(path.relative_to(ROOT).as_posix())
    families = {}
    for result, prefix in FAMILIES.items():
        keys = sorted(
            name for name, item in schema["constructors"].items()
            if item["result"] == result and name.startswith(prefix)
        )
        families[result] = {
            "total": len(keys),
            "no_literal": [name for name in keys if not refs[name]],
            "references": {name: sorted(refs[name]) for name in keys if refs[name]},
        }
    return {
        "tdlib_commit": schema["provenance"]["tdlib_commit"],
        "scope": "Dart string literals only, excluding l10n. Includes fallbacks, not proof of parity.",
        "families": families,
    }


if __name__ == "__main__":
    report = inventory()
    if "--json" in sys.argv:
        print(json.dumps(report, indent=2))
    else:
        print(report["tdlib_commit"], report["scope"])
        for family, row in report["families"].items():
            print(f"{family}  {len(row['no_literal'])}/{row['total']} with no literal")
            if row["no_literal"]:
                print("  " + ", ".join(row["no_literal"]))
