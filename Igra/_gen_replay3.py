import os, re, glob

srcdir = r"C:\Users\Кирилл\Desktop\Игра\_recover\luau"
files = sorted(glob.glob(os.path.join(srcdir, "*.luau")))

WRITE_HINTS = [".Transparency =", ".Color =", ".CFrame =", ".Size =", ".Material =",
               ":Destroy()", "Instance.new", ".Brightness =", ".Shape =", ".Parent ="]
OTHER_LABS = ["Money Factory Lab", "Pet Upgrade Lab", "Toy Lab Yellow", "Toy Lab Purple"]

selected = []
for p in files:
    txt = open(p, encoding="utf-8").read()
    if any(o in txt for o in OTHER_LABS):
        continue
    if "Research Lab" not in txt and "Cutaway Factory Hall" not in txt:
        continue
    if not any(h in txt for h in WRITE_HINTS):
        continue
    if "loadstring" in txt and "Instance.new" not in txt:
        continue
    selected.append((os.path.basename(p), txt))

parts = ["local BLOCKS = {}", "local NAMES = {}"]
for i, (name, txt) in enumerate(selected, 1):
    parts.append(f'NAMES[{i}] = "{name}"')
    parts.append(f"BLOCKS[{i}] = function()\n{txt}\nend -- {name}\n")

parts.append("""
local fails, done = {}, 0
for i = 1, #BLOCKS do
	local fn = BLOCKS[i]
	if type(fn) == "function" then
		local ok, err = pcall(fn)
		if ok then done += 1 else fails[#fails + 1] = NAMES[i] .. " :: " .. tostring(err) end
	end
end
local body = {}
for i = 1, math.min(#fails, 30) do body[#body + 1] = fails[i] end
return "done=" .. done .. "/" .. #BLOCKS .. " fails=" .. #fails .. "\\n" .. table.concat(body, "\\n")
""")

script = "\n".join(parts)
open(r"C:\Users\Кирилл\Desktop\Игра\_recover\replay.luau", "w", encoding="utf-8").write(script)
print("blocks:", len(selected), "chars:", len(script))
