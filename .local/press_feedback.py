import pathlib, re

p = pathlib.Path(r"D:\Projects\MusicBox\MusicBox\Views\LibraryPages.swift")
text = p.read_text(encoding="utf-8")

start = text.index("struct SettingsPageView")
end = text.index("struct ShareSheet")
head, mid, tail = text[:start], text[start:end], text[end:]

before = mid.count(".buttonStyle(.plain)")
mid = mid.replace(".buttonStyle(.plain)", ".buttonStyle(PressableRow(scale: 0.992, dim: 0.92))")
after = mid.count(".buttonStyle(PressableRow(scale: 0.992, dim: 0.92))")

p.write_text(head + mid + tail, encoding="utf-8")
print("replaced plain:", before, "->", after)
