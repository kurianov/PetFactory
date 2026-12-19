import sqlite3, json, os, glob

SID = "ses_d8a298249ffegmqEp57KlSTYnr"
con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()
outdir = r"C:\Users\Кирилл\Desktop\Игра\_recover\code"
os.makedirs(outdir, exist_ok=True)
for f in glob.glob(os.path.join(outdir, "*.js")):
    os.remove(f)

rows = cur.execute("select ordinal, time_created, data from session_part where session_id=? and type='tool' order by time_created", (SID,)).fetchall()

seq = 0
manifest = []
for o, tc, d in rows:
    p = json.loads(d)
    if p.get("name") != "execute":
        continue
    code = ((p.get("state") or {}).get("input") or {}).get("code") or ""
    if "execute_luau" not in code and "script_edit" not in code:
        continue
    seq += 1
    fn = f"{seq:04d}.js"
    with open(os.path.join(outdir, fn), "w", encoding="utf-8") as f:
        f.write(code)
    writes = ("Instance.new" in code) or ("script_edit" in code) or ("script_create" in code)
    manifest.append((seq, tc, len(code), writes, o))

with open(os.path.join(outdir, "manifest.txt"), "w", encoding="utf-8") as f:
    for seq, tc, l, w, o in manifest:
        f.write(f"{seq:04d} len={l:6d} writes={w} ord={o}\n")

print("total", seq, "writes", sum(1 for m in manifest if m[3]))
