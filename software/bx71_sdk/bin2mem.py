"""Convert raw little-endian .bin to Xilinx .mem (32768 x 32-bit hex words)."""
import sys


def main():
    if len(sys.argv) < 3:
        print("Usage: bin2mem.py <input.bin> <output.mem> [depth=32768]", file=sys.stderr)
        sys.exit(2)
    in_bin = sys.argv[1]
    out_mem = sys.argv[2]
    depth = int(sys.argv[3]) if len(sys.argv) > 3 else 32768

    with open(in_bin, "rb") as f:
        data = f.read()

    if len(data) > depth * 4:
        raise ValueError(f"Binary size {len(data)} exceeds BRAM capacity {depth * 4} bytes")

    if len(data) % 4 != 0:
        data += b"\x00" * (4 - (len(data) % 4))

    words = [int.from_bytes(data[i : i + 4], "little") for i in range(0, len(data), 4)]
    words.extend([0] * (depth - len(words)))

    with open(out_mem, "w", encoding="ascii", newline="\n") as f:
        for w in words:
            f.write(f"{w:08X}\n")

    print(f"Wrote {out_mem}: {len(data)} bytes ({len(data)//4} words used / {depth} total)")


if __name__ == "__main__":
    main()
