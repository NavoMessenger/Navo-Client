#!/usr/bin/env python3
"""Review new local presentation values without forcing artwork into UI tokens.

Run without arguments in CI. Use --report PATH to inspect every Dart file,
including theme roots and files with no local values. --update rewrites the
reviewed per-file ceilings explicitly, never as part of a normal check.
"""
import argparse
import csv
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BUDGET = ROOT / 'tool/ui_style_budget.csv'
RULES = {
    'hex': r'\bColor\(0x[\da-fA-F]{8}\)',
    'radius': r'\bBorderRadius\.circular\([0-9]+(?:\.[0-9]+)?\)',
    'size': r'\bfontSize:\s*\d+(?:\.\d+)?',
    'raw_accent': r'\bAppTheme\.brand\b',
    'material': r'\bIcons\.\w+',
    'cupertino': r'\bCupertinoIcons\.\w+',
}
COUNTERS = {key: re.compile(pattern) for key, pattern in RULES.items()}
WIDGET = re.compile(
    r'\bclass\s+(\w+)(?:<[^>]*>)?\s+extends\s+'
    r'(?:StatelessWidget|StatefulWidget|State|InheritedWidget|'
    r'SingleChildRenderObjectWidget|MultiChildRenderObjectWidget|'
    r'CustomPainter|ConsumerWidget|HookWidget)\b'
)
SHARED = re.compile(
    r'\b(?:AppColors|AppTextStyle|AppTextSize|AppRadius|AppSpacing|'
    r'AppInsets|AppIcon|HeroAppIcons|NavoGlyph|Navo\w+|NavHeader|'
    r'Settings\w+|glass(?:Panel|Bar|Card|IconButton|Surface)|'
    r'context\.colors|Theme\.of)\b'
)


def inspect():
    for source in sorted((ROOT / 'lib').rglob('*.dart')):
        path = source.relative_to(ROOT)
        # Keep scope comparable to the design inventory. Counts are review
        # signals, not a parser or proof of runtime visual coverage.
        text = re.sub(r'//[^\n]*', '', source.read_text(encoding='utf-8'))
        owner = path.parts[1]
        if source.name.endswith(('.g.dart', '.freezed.dart')):
            owner = 'generated'
        elif owner not in {'theme', 'tdlib', 'l10n'}:
            owner = 'client'
        counts = {name: len(rule.findall(text)) for name, rule in COUNTERS.items()}
        yield dict(path=path.as_posix(), scope=owner,
                   widgets=' '.join(WIDGET.findall(text)),
                   shared=' '.join(sorted(set(SHARED.findall(text)))),
                   **counts)


def write_csv(path, keys, rows):
    with path.open('w', encoding='utf-8', newline='') as output:
        writer = csv.DictWriter(output, fieldnames=keys, extrasaction='ignore',
                                lineterminator='\n')
        writer.writeheader()
        writer.writerows(rows)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--report', type=Path)
    cli.add_argument('--update', action='store_true')
    args = cli.parse_args()
    rows = list(inspect())
    client = [row for row in rows if row['scope'] == 'client']
    keys = ['path', *RULES]
    if args.report:
        write_csv(args.report, ['path', 'scope', 'widgets', 'shared', *RULES], rows)
    if args.update:
        write_csv(BUDGET, keys, (r for r in client if any(r[k] for k in RULES)))
    with BUDGET.open(encoding='utf-8', newline='') as baseline:
        limits = {row['path']: row for row in csv.DictReader(baseline)}
    failures = 0
    for row in client:
        for key in RULES:
            limit = int(limits.get(row['path'], {}).get(key, 0))
            if row[key] > limit:
                print(f"{row['path']}: {key} {limit} -> {row[key]}", file=sys.stderr)
                failures += 1
    print(f"Checked {len(rows)} Dart sources, {len(client)} client files.",
          {key: sum(r[key] for r in client) for key in RULES})
    if failures:
        print('Use shared UI roles or review any new exception in the budget diff.',
              file=sys.stderr)
    return int(bool(failures))


if __name__ == '__main__':
    sys.exit(main())
