import struct, zstandard

def chunks_of(path):
    data = open(path, "rb").read()
    print(f"\n{path} size={len(data)}")
    version = struct.unpack("<H", data[8:10])[0]
    header = 26 if version >= 500 else 10
    print("version", version, "header", header)
    off = header
    res = []
    while off + 16 <= len(data):
        name = data[off:off+4]
        if name == b'\x00\x00\x00\x00':
            break
        comp, uncomp, _ = struct.unpack("<III", data[off+4:off+16])
        if comp == 0:
            body = data[off+16:off+16+uncomp]
        else:
            body = data[off+16:off+16+comp]
        res.append((name, comp, uncomp, body))
        print("   chunk", name, "comp", comp, "uncomp", uncomp)
        off += 16 + (comp if comp else uncomp)
    return res

c1 = chunks_of(r"C:\Users\Кирилл\Documents\PetFactory.rbxl")
c2 = chunks_of(r"C:\Users\Кирилл\Desktop\Игра\_backup_autosave_0115.rbxl")
