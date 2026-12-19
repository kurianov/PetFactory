import os, re, glob

srcdir = r"C:\Users\Кирилл\Desktop\Игра\_recover\luau"
files = sorted(glob.glob(os.path.join(srcdir, "*.luau")))

WRITE_HINTS = [".Transparency =", ".Color =", ".CFrame =", ".Size =", ".Material =",
               ":Destroy()", "Instance.new", ".Brightness =", ".Shape =", ".Parent ="]
OTHER_LABS = ["Money Factory Lab", "Pet Upgrade Lab", "Toy Lab Yellow", "Toy Lab Purple"]

selected = []
for p in files:
    txt = open(p, encoding="utf-8").read()
    if any(o in txt for o in OTHER_LABS):
        continue
    if "Research Lab" not in txt and "Cutaway Factory Hall" not in txt:
        continue
    if not any(h in txt for h in WRITE_HINTS):
        continue
    if "loadstring" in txt and "Instance.new" not in txt:
        continue
    selected.append((os.path.basename(p), txt))

print("selected blocks:", len(selected))

def strip_returns(txt):
    out = []
    for line in txt.split("\n"):
        if re.match(r"^\s*return\b", line):
            out.append(re.sub(r"^(\s*)return\b.*$", r"\1-- return stripped", line))
        else:
            out.append(line)
    return "\n".join(out)

parts = []
for name, txt in selected:
    body = strip_returns(txt)
    parts.append(f"-- >>> {name}\npcall(function()\n{body}\nend)\n")

script = "\n".join(parts)
outp = r"C:\Users\Кирилл\Desktop\Игра\_recover\replay.luau"
open(outp, "w", encoding="utf-8").write(script)
print("replay script chars:", len(script))

# погрузочная обёртка для отчёта
open(r"C:\Users\Кирилл\Desktop\Игра\_recover\_names.txt", "w", encoding="utf-8").write(
    "\n".join(n for n, _ in selected))
