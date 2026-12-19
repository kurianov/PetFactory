import sqlite3, json, re, os

SID = "ses_d8a298249ffegmqEp57KlSTYnr"
con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()
rows = cur.execute("select ordinal, time_created, data from session_part where session_id=? and type='tool' order by time_created", (SID,)).fetchall()


def decode_js_template(code):
    """Extract `...` template literal after 'source:' with JS escape semantics."""
    m = re.search(r"source:\s*`", code)
    if not m:
        return None
    i = m.end()
    buf = []
    n = len(code)
    while i < n:
        ch = code[i]
        if ch == "\\" and i + 1 < n:
            nx = code[i + 1]
            if nx == "n":
                buf.append("\n")
            elif nx == "t":
                buf.append("\t")
            elif nx == "r":
                buf.append("\r")
            elif nx == "`":
                buf.append("`")
            elif nx == "$":
                buf.append("$")
            elif nx == "\\":
                buf.append("\\")
            else:
                buf.append("\\" + nx)
            i += 2
            continue
        if ch == "`":
            break
        buf.append(ch)
        i += 1
    return "".join(buf)


PROP = re.compile(r"^\s*(?:[\w\.\(\)\[\]\"']+?)\.(?:Color|Color3|Transparency|Size|CFrame|Position|Orientation|Material|Brightness|Range|Shadows|Shape|Parent|Value|Enabled|Name|Reflectance|CastShadow|CanCollide|CanQuery|CanTouch|Source|Text|TextColor3|TextSize|Face|CanvasSize|LightInfluence|PixelsPerStud|SizingMode|ActionText|ObjectText|KeyboardKeyCode|HoldDuration|MaxActivationDistance|RequiresLineOfSight|Center|Radius|Gravity|Owner|Locked|CollisionGroup)\s*=", re.M)

OTHER = ["Money Factory Lab", "Pet Upgrade Lab", "Toy Lab Yellow", "Toy Lab Purple"]

blocks = []
seq = 0
for o, tc, d in rows:
    p = json.loads(d)
    if p.get("name") != "execute":
        continue
    code = ((p.get("state") or {}).get("input") or {}).get("code") or ""
    if "execute_luau" not in code:
        continue
    src = decode_js_template(code)
    if not src:
        continue
    if "Research Lab" not in src and "Cutaway Factory Hall" not in src:
        continue
    creates = "Instance.new(" in src
    destroys = ":Destroy()" in src
    props = bool(PROP.search(src))
    if not (creates or destroys or props):
        continue
    if "loadstring" in src and not creates:
        continue
    other = any(x in src for x in OTHER)
    seq += 1
    blocks.append({"seq": seq, "ord": o, "src": src, "creates": creates,
                   "destroys": destroys, "props": props, "other": other,
                   "len": len(src)})

print("candidate blocks:", len(blocks))
print("with other labs:", sum(1 for b in blocks if b["other"]))
for b in blocks:
    if b["other"]:
        first = b["src"].strip().split("\n")[0][:70]
        print(f"  seq={b['seq']:3d} len={b['len']:5d} creates={b['creates']} destr={b['destroys']} | {first}")

json.dump(blocks, open(r"C:\Users\Кирилл\Desktop\Игра\_recover\blocks.json", "w", encoding="utf-8"), ensure_ascii=False)
