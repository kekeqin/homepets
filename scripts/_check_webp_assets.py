from __future__ import annotations

import re
from pathlib import Path

root = Path("app")
assets = Path("app/assets")
missing: list[str] = []
checked = 0
for dart in list((root / "lib").rglob("*.dart")) + list((root / "test").rglob("*.dart")):
    text = dart.read_text(encoding="utf-8")
    for m in re.finditer(r"['\"](assets/[^'\"]+\.webp)['\"]", text):
        checked += 1
        if not (root / m.group(1)).exists():
            missing.append(m.group(1))
    for m in re.finditer(r"['\"]((?:images|scenes)/[^'\"]+\.webp)['\"]", text):
        checked += 1
        if not (assets / m.group(1)).exists():
            missing.append(m.group(1))

print(f"checked={checked} missing={len(set(missing))}")
for rel in sorted(set(missing)):
    print(" ", rel)
