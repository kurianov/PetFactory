import sqlite3, json, re

SID = "ses_d8a298249ffegmqEp57KlSTYnr"
con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()
rows = cur.execute("select ordinal, time_created, data from session_part where session_id=? and type='tool' order by time_created", (SID,)).fetchall()

best = None
for o, tc, d in rows:
    p = json.loads(d)
    if p.get("name") != "execute":
        continue
    code = ((p.get("state") or {}).get("input") or {}).get("code") or ""
    if "CoreAnimation" not in code:
        continue
    # ищем присваивание const src = `...`
    m = re.search(r"const src = `", code)
    if not m:
        continue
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
            break
        buf.append(ch)
        i += 1
    src = "".join(buf)
    if len(src) > 1000:
        best = src
        print("found CoreAnimation source, len", len(src))

open(r"C:\Users\Кирилл\Desktop\Игра\_recover\CoreAnimation.luau", "w", encoding="utf-8", newline="\n").write(best or "")
print("saved:", bool(best))
