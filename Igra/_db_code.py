import sqlite3, json, os, re

SID = "ses_d8a298249ffegmqEp57KlSTYnr"
con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()
outdir = r"C:\Users\Кирилл\Desktop\Игра\_recover\code"
os.makedirs(outdir, exist_ok=True)

rows = cur.execute("select ordinal, data from session_part where session_id=? and type='tool' order by ordinal", (SID,)).fetchall()

n = 0
manifest = []
for o, d in rows:
    p = json.loads(d)
    if p.get("name") != "execute":
        continue
    st = p.get("state") or {}
    inp = st.get("input") or {}
    code = inp.get("code") or ""
    if "execute_luau" not in code and "script_edit" not in code:
        continue
    path = os.path.join(outdir, f"{o:05d}.js")
    with open(path, "w", encoding="utf-8") as f:
        f.write(code)
    n += 1
    tags = []
    for k in ["Architecture","FloorDetail","CeilingBeams","CeilingPanels","Approach","Props","SlotSigns","Wires","Slots","Pads","Core_","OrbitSeg","Rack","Pod","Sign","Lamp","Research Lab","Slot_0"]:
        if k in code:
            tags.append(k)
    manifest.append((o, len(code), ",".join(tags[:8])))

print("files:", n)
manifest.sort(key=lambda r: -r[1])
for o, l, t in manifest[:45]:
    print(f"ord={o:5d} len={l:6d} {t}")
