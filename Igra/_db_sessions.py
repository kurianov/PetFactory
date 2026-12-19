import sqlite3, json

con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()
rows = cur.execute("select id, directory, title, time_created, time_updated from session_v2 order by time_updated desc").fetchall()
for r in rows:
    print(r[0], "|", r[1], "|", (r[2] or "")[:60], "|", r[3], "|", r[4])
