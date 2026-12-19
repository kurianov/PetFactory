import struct, sys, zlib

path = r"C:\Users\Кирилл\Documents\PetFactory.rbxl"
data = open(path, "rb").read()
print("size", len(data))
print("magic", data[:8], "version", struct.unpack("<H", data[8:10])[0])

off = 10
chunks = []
while off + 16 <= len(data):
    name = data[off:off+4]
    if name == b'\x00\x00\x00\x00':
        break
    comp, uncomp, reserved = struct.unpack("<III", data[off+4:off+16])
    body = data[off+16:off+16+comp]
    chunks.append((name, comp, uncomp, body))
    off += 16 + comp
    if comp == 0:
        break

for name, comp, uncomp, body in chunks:
    print(name, "comp", comp, "uncomp", uncomp)
