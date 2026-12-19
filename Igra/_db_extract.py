import sqlite3, json, os

SID = "ses_d8a298249ffegmqEp57KlSTYnr"
con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()

outdir = r"C:\Users\Кирилл\Desktop\Игра\_recover"
os.makedirs(outdir, exist_ok=True)

rows = cur.execute("select ordinal, type, data from session_part where session_id=? and type='tool' order by ordinal", (SID,)).fetchall()

idx = []
for o, t, d in rows:
    p = json.loads(d)
    name = p.get("name")
    st = p.get("state") or {}
    inp = st.get("input") or {}
    blob = json.dumps(inp, ensure_ascii=False)
    idx.append((o, name, len(blob)))

names = {}
for o, n, l in idx:
    names[n] = names.get(n, 0) + 1
print("tool counts:", names)

with open(os.path.join(outdir, "all_calls.txt"), "w", encoding="utf-8") as f:
    for o, t, d in rows:
        p = json.loads(d)
        name = p.get("name")
        st = p.get("state") or {}
        inp = st.get("input") or {}
        blob = json.dumps(inp, ensure_ascii=False)
        f.write(f"\n===== ordinal={o} tool={name} len={len(blob)}\n")
        f.write(blob)
        f.write("\n")
print("written", os.path.join(outdir, "all_calls.txt"))
