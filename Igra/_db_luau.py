import sqlite3, json, os, re, glob

SID = "ses_d8a298249ffegmqEp57KlSTYnr"
con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()
outdir = r"C:\Users\Кирилл\Desktop\Игра\_recover\luau"
os.makedirs(outdir, exist_ok=True)
for f in glob.glob(os.path.join(outdir, "*.luau")):
    os.remove(f)

rows = cur.execute("select ordinal, time_created, data from session_part where session_id=? and type='tool' order by time_created", (SID,)).fetchall()

def extract_luau(code):
    """Pull the template-literal passed as source: `...` after source:"""
    m = re.search(r"source:\s*`", code)
    if not m:
        return None
    i = m.end()
    buf = []
    while i < len(code):
        ch = code[i]
        if ch == "\\" and i + 1 < len(code):
            nx = code[i+1]
            buf.append({"n": "\n", "t": "\t", "`": "`", "\\": "\\", "$": "$"}.get(nx, "\\" + nx))
            i += 2
            continue
        if ch == "`":
            break
        buf.append(ch)
        i += 1
    return "".join(buf)

seq = 0
index = []
for o, tc, d in rows:
    p = json.loads(d)
    name = p.get("name")
    inp = ((p.get("state") or {}).get("input") or {})
    if name == "execute":
        code = inp.get("code") or ""
        src = extract_luau(code)
        if src is None:
            continue
        seq += 1
        fn = f"{seq:04d}.luau"
        open(os.path.join(outdir, fn), "w", encoding="utf-8").write(src)
        targets = []
        for k in ["Architecture","FloorDetail","CeilingBeams","CeilingPanels","Approach","Props","SlotSigns","Wires","Slots","Core","Box_001","WallSeg","LabRoof","CoreAnimation","CoreDisplay","ResearchScreen","FactoryStats"]:
            if k in src:
                targets.append(k)
        destroys = src.count(":Destroy()")
        index.append((seq, fn, len(src), destroys, ",".join(targets)))
    elif name in ("modify", "create", "delete", "move"):
        seq += 1
        fn = f"{seq:04d}.{name}.json"
        open(os.path.join(outdir, fn), "w", encoding="utf-8").write(json.dumps(inp, ensure_ascii=False, indent=1))
        index.append((seq, fn, 0, 0, "../" + name))

with open(os.path.join(outdir, "_index.txt"), "w", encoding="utf-8") as f:
    for seq, fn, l, d, t in index:
        f.write(f"{fn:20} len={l:6d} destroys={d:3d} [{t}]\n")

print("luau blocks:", sum(1 for i in index if i[1].endswith(".luau")))
print("ops:", len(index))
