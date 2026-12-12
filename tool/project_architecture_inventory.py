"""Content-free local inventory of module size and Dart import coupling."""
import json
import re
import sys
from collections import Counter
from pathlib import Path

root = Path(__file__).resolve().parents[1]
files = sorted((root / "lib").rglob("*.dart"))
sources = {p.relative_to(root).as_posix(): p.read_text() for p in files}
edges = {name: set() for name in sources}
for name, source in sources.items():
    for target in re.findall(r"(?:import|export)\s+['\"]([^'\"]+)", source):
        if target.startswith("package:navo/"):
            local = "lib/" + target.removeprefix("package:navo/")
        elif ":" not in target:
            local = (root / name).parent.joinpath(target).resolve().relative_to(root).as_posix()
        else:
            continue
        if local in sources:
            edges[name].add(local)

sys.setrecursionlimit(10000)
index, low, stack, active, components = {}, {}, [], set(), []

def visit(node):
    index[node] = low[node] = len(index)
    stack.append(node)
    active.add(node)
    for neighbor in sorted(edges[node]):
        if neighbor not in index:
            visit(neighbor)
            low[node] = min(low[node], low[neighbor])
        elif neighbor in active:
            low[node] = min(low[node], index[neighbor])
    if low[node] == index[node]:
        component = []
        while True:
            item = stack.pop()
            active.remove(item)
            component.append(item)
            if item == node:
                break
        if len(component) > 1:
            components.append(sorted(component))

for node in edges:
    if node not in index:
        visit(node)

incoming = Counter(target for targets in edges.values() for target in targets)
report = {
    "dart_files": len(sources),
    "physical_lines": sum(len(text.splitlines()) for text in sources.values()),
    "modules": dict(Counter(name.split("/")[1] for name in sources).most_common()),
    "largest_files": sorted(({'file': name, 'lines': len(text.splitlines())}
        for name, text in sources.items()), key=lambda x: -x['lines'])[:20],
    "most_imported": incoming.most_common(15),
    "cyclic_components": [{'size': len(items), 'sample': items[:20]}
        for items in sorted(components, key=len, reverse=True)[:10]],
    "filtered_update_subscriptions": sum(len(re.findall(r"\.subscribe(?:All)?\(\s*types:", s)) for s in sources.values()),
    "wildcard_update_subscriptions": sum(len(re.findall(r"\.subscribe(?:All)?\(\)", s)) for s in sources.values()),
    "other_surfaces": {
        "backend_function_entrypoints": len(list((root / 'backend/functions').glob('*/index.ts'))),
        "backend_sql_migrations": len(list((root / 'backend/supabase/migrations').glob('*.sql'))),
        "admin_ts_vue_files": sum(1 for p in (root / 'backend/admin/src').rglob('*') if p.suffix in {'.ts', '.vue'}),
        "website_ts_tsx_files": sum(1 for folder in ['src', 'app', 'components', 'lib']
            for p in (root / 'website' / folder).rglob('*') if p.suffix in {'.ts', '.tsx'}),
    },
}
output = json.dumps(report, ensure_ascii=False, indent=2) + "\n"
if len(sys.argv) > 1:
    Path(sys.argv[1]).write_text(output)
else:
    print(output, end="")
