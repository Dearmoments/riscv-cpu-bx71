"""Convert Quartus .mif or raw .bin to Xilinx .mem (32-bit hex) and little-endian .bin."""
import os
import re
import sys

def mif_to_words(mif_path, depth=16384):
    mem = [0] * depth
    with open(mif_path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            m = re.match(r"^\s*([0-9A-Fa-f]+)\s*:\s*([0-9A-Fa-f]{8})\s*;", line)
            if m:
                addr = int(m.group(1), 16)
                val = int(m.group(2), 16)
                if addr < depth:
                    mem[addr] = val
    return mem

def main():
    repo = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
    mif_path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(repo, "fpga", "tb", "core_test", "file", "bin.mif")
    out_dir = os.path.join(repo, "fpga", "bx71", "mem")
    os.makedirs(out_dir, exist_ok=True)

    mem = mif_to_words(mif_path, 16384)
    mem_path = os.path.join(out_dir, "bin_init.mem")
    with open(mem_path, "w", encoding="ascii", newline="\n") as f:
        for w in mem:
            f.write(f"{w:08X}\n")

    last_nz = max((i for i, w in enumerate(mem) if w != 0), default=0)
    bin_path = os.path.join(out_dir, "demo_04_printf.bin")
    with open(bin_path, "wb") as f:
        for w in mem[: last_nz + 1]:
            f.write(w.to_bytes(4, "little"))

    print(f"Wrote {mem_path} (16384 words) and {bin_path} ({(last_nz + 1) * 4} bytes, {last_nz + 1} words)")
    print("First 4 words:", [f"0x{w:08X}" for w in mem[:4]])

if __name__ == "__main__":
    main()
