import pathlib, re

root = pathlib.Path(r"D:\Projects\MusicBox\MusicBox")
OLD = ".buttonStyle(.plain)"
NEW = ".buttonStyle(PressableIcon())"

changed_files = []
total = 0
for f in sorted(root.rglob("*.swift")):
    if f.name == "Theme.swift":
        continue
    lines = f.read_text(encoding="utf-8").splitlines(keepends=True)
    changed = 0
    for i, line in enumerate(lines):
        if OLD not in line.strip():
            continue
        window = "".join(lines[max(0, i - 9):i])
        has_image = "Image(systemName:" in window
        # 纯图标按钮：label 里只有一个 Image，没有文字
        has_text = re.search(r'Text\("', window) is not None
        if has_image and not has_text:
            lines[i] = line.replace(OLD, NEW)
            changed += 1
    if changed:
        f.write_text("".join(lines), encoding="utf-8")
        changed_files.append((f.name, changed))
        total += changed

for name, n in changed_files:
    print(f"{name}: {n}")
print("total:", total)
