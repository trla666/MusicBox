import re, sys, pathlib

root = pathlib.Path(r"D:\Projects\MusicBox\MusicBox")
bad = 0
for f in root.rglob("*.swift"):
    for i, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
        s = line.strip()
        if not s or s.startswith("//") or s.startswith("///"):
            continue
        # 去掉转义引号后统计
        clean = s.replace('\\"', "")
        n = clean.count('"')
        if n % 2 == 1:
            print(f"{f.name}:{i}: 引号奇数({n})  {s[:90]}")
            bad += 1
print("suspect lines:", bad)
