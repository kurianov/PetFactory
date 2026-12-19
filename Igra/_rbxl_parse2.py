import struct, zstandard, io, re

def load(path):
    data = open(path, "rb").read()
    off = 26
    chunks = []
    while off + 16 <= len(data):
        name = data[off:off+4]
        if name == b'\x00\x00\x00\x00':
            break
        comp, uncomp, _ = struct.unpack("<III", data[off+4:off+16])
        body = data[off+16:off+16+comp]
        chunks.append((name, comp, uncomp, body))
        off += 16 + comp
        if comp == 0:
            break
    out = b""
    for name, comp, uncomp, body in chunks:
        if comp == 0:
            out += body
        elif body[:2] == b'\x28\xb5':
            out += zstandard.ZstdDecompressor().decompress(body, max_output_size=uncomp)
        elif body[:3] == b'\x1f\x8b\x08':
            import gzip; out += gzip.decompress(body)
        else:
            out += zstandard.ZstdDecompressor().decompress(body, max_output_size=uncomp)
    return out

for path in [r"C:\Users\Кирилл\Documents\PetFactory.rbxl",
             r"C:\Users\Кирилл\Desktop\Игра\_backup_autosave_0115.rbxl"]:
    raw = load(path)
    print("\n==", path, "decoded", len(raw))
    for kw in ["Research Lab","CoreAnimation","CoreDisplay","Slot_07","OrbitSeg","Rack0","ResearchScreen","FactoryStats","Knowledge"]:
        print(f"  {kw:16} {'FOUND' if kw.encode() in raw else '-'}")
