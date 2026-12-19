import sqlite3, json, re, os

SID = "ses_d8a298249ffegmqEp57KlSTYnr"
con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()
rows = cur.execute("select ordinal, time_created, data from session_part where session_id=? and type='tool' order by time_created", (SID,)).fetchall()

outdir = r"C:\Users\Кирилл\Desktop\Игра\_recover\raw"
os.makedirs(outdir, exist_ok=True)


def decode(code):
    """Decode the JS template literal that follows 'source:' exactly as JS would."""
    m = re.search(r"source:\s*`", code)
    if not m:
        return None
    i, n = m.end(), len(code)
    buf = []
    while i < n:
        ch = code[i]
        if ch == "\\" and i + 1 < n:
            nx = code[i + 1]
            buf.append({"n": "\n", "t": "\t", "r": "\r", "`": "`", "$": "$", "\\": "\\"}.get(nx, "\\" + nx))
            i += 2
            continue
        if ch == "`":
            return "".join(buf)
        buf.append(ch)
        i += 1
    return None


OTHER = ["Money Factory Lab", "Pet Upgrade Lab", "Toy Lab Yellow", "Toy Lab Purple"]
MANIFEST = []

seq = 0
for o, tc, d in rows:
    p = json.loads(d)
    if p.get("name") != "execute":
        continue
    code = ((p.get("state") or {}).get("input") or {}).get("code") or ""
    if "execute_luau" not in code:
        continue
    src = decode(code)
    if not src:
        continue
    if "Research Lab" not in src and "Cutaway Factory Hall" not in src:
        continue
    if any(x in src for x in OTHER):
        continue
    if not re.search(r"Instance\.new\(|:Destroy\(\)|\.\w+\s*=", src):
        continue
    seq += 1
    fn = f"{seq:03d}.luau"
    open(os.path.join(outdir, fn), "w", encoding="utf-8", newline="\n").write(src)
    # первая содержательная строка
    first = next((l.strip() for l in src.split("\n") if l.strip() and not l.strip().startswith("--")), "")
    MANIFEST.append((fn, len(src), src.count("Instance.new("), src.count(":Destroy()"), first[:80]))

with open(os.path.join(outdir, "_manifest.txt"), "w", encoding="utf-8") as f:
    for fn, l, c, dd, first in MANIFEST:
        f.write(f"{fn} len={l:5d} new={c:3d} destr={dd} | {first}\n")

print("written", seq, "files to", outdir)
