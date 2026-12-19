import sqlite3, json, re, sys

SID = "ses_d8a298249ffegmqEp57KlSTYnr"
con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()

rows = cur.execute("select ordinal, type, data from session_part where session_id=? order by ordinal", (SID,)).fetchall()
print("parts:", len(rows))
types = {}
for o, t, d in rows:
    types[t] = types.get(t, 0) + 1
print(types)

# sample one tool part
for o, t, d in rows:
    if t == "tool":
        print("\n--- sample tool part ordinal", o)
        print(d[:1500])
        break
