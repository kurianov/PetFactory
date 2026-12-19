import os, re, glob

rawdir = r"C:\Users\Кирилл\Desktop\Игра\_recover\raw"
files = sorted(glob.glob(os.path.join(rawdir, "[0-9][0-9][0-9].luau")))

# Какие папки лаборатории каждый блок создаёт/пересоздаёт.
FOLDER_PAT = re.compile(r'Name\s*=\s*"([A-Za-z_][A-Za-z0-9_]*)"')

ctr = []
for p in files:
    src = open(p, encoding="utf-8").read()
    if "Instance.new(" not in src:
        continue
    names = FOLDER_PAT.findall(src)
    folders = [n for n in names if n in {"Architecture","FloorDetail","CeilingBeams","CeilingPanels",
                                         "Approach","Props","SlotSigns","Slots","Wires","Core",
                                         "CorePlatform","CeilingRig","RingRig","OrbitRig","Holograms"}]
    ctr.append({"file": os.path.basename(p), "len": len(src), "folders": folders,
                "new": src.count("Instance.new("), "destroy": src.count(":Destroy()")})

for c in ctr:
    print(f"{c['file']} len={c['len']:5d} new={c['new']:3d} destr={c['destroy']:2d} folders={','.join(c['folders'])}")
print("total builders:", len(ctr))
