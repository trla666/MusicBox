import pathlib

target = pathlib.Path(r"D:\Projects\MusicBox\MusicBox")

NEW = ".buttonStyle(PressableRow(scale: 0.994, dim: 0.94))"
OLD = ".buttonStyle(.plain)"

# 只改"包着 SongRowView 的 Button"：这些是列表里最常点的行，
# 系统 plain 样式按下毫无反馈，点完像什么都没发生
total = 0
for f in target.rglob("*.swift"):
    lines = f.read_text(encoding="utf-8").splitlines(keepends=True)
    changed = 0
    for i, line in enumerate(lines):
        if OLD not in line.strip():
            continue
        window = "".join(lines[max(0, i - 12):i])
        if "SongRowView(" in window:
            lines[i] = line.replace(OLD, NEW)
            changed += 1
    if changed:
        f.write_text("".join(lines), encoding="utf-8")
        print(f"{f.name}: {changed}")
        total += changed
print("total:", total)
