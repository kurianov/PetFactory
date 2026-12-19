import sqlite3, sys

con = sqlite3.connect('file:C:/Users/Кирилл/.local/share/opencode/opencode.db?mode=ro', uri=True)
cur = con.cursor()
tables = [r[0] for r in cur.execute("select name from sqlite_master where type='table' order by name")]
print("TABLES:", tables)
for t in tables:
    try:
        cols = [c[1] for c in cur.execute(f"pragma table_info({t})")]
        cnt = cur.execute(f"select count(*) from {t}").fetchone()[0]
        print(f"\n-- {t} ({cnt}) cols={cols}")
    except Exception as e:
        print(f"\n-- {t} ERR {e}")
