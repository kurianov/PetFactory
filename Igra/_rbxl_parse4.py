import struct, zstandard, sys

def load_chunks(path):
    data = open(path, "rb").read()
    assert data[:8] == b"<roblox!", "not rbxl"
    # 8 magic + 6 signature + 2 version + 4 classcount + 4 instancecount + 8 reserved
    off = 32
    out = {}
    while off + 16 <= len(data):
        name = data[off:off+4]
        if name == b'\x00\x00\x00\x00':
            break
        comp, uncomp = struct.unpack("<II", data[off+4:off+12])
        body = data[off+16:off+16+(comp if comp else uncomp)]
        if comp:
            if body[:4] == b'\x28\xb5\x2f\xfd':
                body = zstandard.ZstdDecompressor().decompress(body, max_output_size=uncomp)
            elif body[:3] == b'\x1f\x8b\x08':
                import gzip; body = gzip.decompress(body)
            else:
                body = zstandard.ZstdDecompressor().decompress(body, max_output_size=uncomp)
        out[name] = body
        off += 16 + (comp if comp else uncomp)
    return out

for p in [r"C:\Users\Кирилл\Documents\PetFactory.rbxl",
          r"C:\Users\Кирилл\Desktop\Игра\_backup_autosave_0115.rbxl"]:
    ch = load_chunks(p)
    print("\n==", p)
    for k, v in ch.items():
        print("  chunk", k, len(v))
    inst = ch.get(b"INST", b"")
    print("  INST decodes to", len(inst), "bytes; script names probe:")
    for kw in ["Research Lab","CoreAnimation","CoreDisplay","Slot_07","OrbitSeg","Rack0","ResearchScreen","FactoryStats"]:
        print(f"    {kw:16} {'FOUND' if kw.encode() in inst else '-'}")
