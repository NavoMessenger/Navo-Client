#!/usr/bin/env python3
"""Inventory app-owned presentation entry points; source coverage is not UI QA."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
rows = []
for path in sorted((root / 'lib').rglob('*.dart')):
    source = path.read_text()
    if not (re.search(r'(view|screen|page)\.dart$', path.name) or
            path.name in {'confirm_dialog.dart', 'glass_popup_menu.dart',
                          'overlay_frame.dart', 'main_tab_view.dart',
                          'desktop_aux_window_main.dart', 'mini_app_window_main.dart'}):
        continue
    shared = sorted(set(re.findall(
        r'\b(?:NavoGlass\w+|NavHeader|SettingsCard|SettingsRow|glassIconButton|'
        r'glassSurface|glassCard|glassPanel|glassBar|showGlass\w+|showOverlayRoute)\b', source)))
    drag = sorted(set(re.findall(r'\b(?:DropTarget|ReorderableListView|navoReorderProxy|NavoDropFeedback)\b', source)))
    rows.append((path.relative_to(root).as_posix(), ', '.join(shared) or 'root theme / embedded content; inspect entry',
                 ', '.join(drag) or '—'))
print('# Apple 设计覆盖清单\n')
print('由 `python3 tool/audit_apple_design.py` 生成；列出直接接入点，不把源码匹配视为功能或实机视觉验收。')
print('主应用页面继承全局主题与路由动效；第三方网页和系统界面保持原生。入口名称、路由与业务回调本轮未重排。\n')
print(f'共 {len(rows)} 个页面或共享呈现入口。每页四端截图、键盘、手势及功能验收目前均待实际执行。\n')
print('| 页面／入口 | 直接共享视觉接入 | 拖拽接入 | 实机验收 |')
print('| --- | --- | --- | --- |')
for path, shared, drag in rows:
    print(f'| `{path}` | {shared} | {drag} | 待验收 |')
