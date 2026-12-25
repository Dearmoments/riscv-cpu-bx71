"""Capture a real BX71 text RAM dump and render its 8x16 font as SVG."""
import argparse
from pathlib import Path
from time import monotonic

PALETTE = '000000 0000aa 00aa00 00aaaa aa0000 aa00aa aa5500 aaaaaa 555555 5555ff 55ff55 55ffff ff5555 ff55ff ffff55 ffffff'.split()
FONT = Path(__file__).resolve().parents[1] / 'mem' / 'hdmi_font.mem'


def capture(port, demo):
    import serial
    with serial.Serial(port, 115200, timeout=0.1) as link:
        link.reset_input_buffer()
        link.write(b'v' if demo else b'screen\r\n')
        data, end = bytearray(), monotonic() + 6
        while b'VRAM_END' not in data and monotonic() < end:
            data += link.read(max(link.in_waiting, 1))
    return bytes(data).decode('ascii')


def decode(data):
    if 'VRAM_BEGIN' not in data or 'VRAM_END' not in data:
        raise ValueError('Incomplete serial frame')
    lines = data.split('VRAM_BEGIN', 1)[1].split('VRAM_END', 1)[0].strip().splitlines()
    if len(lines) != 30:
        raise ValueError('Expected 30 rows')
    cells = []
    for line in lines:
        row = []
        if len(line) % 6:
            raise ValueError('Truncated run')
        for i in range(0, len(line), 6):
            n = int(line[i:i+2], 16)
            v = int(line[i+2:i+6], 16)
            if n == 0 or not 32 <= (v & 255) < 127:
                raise ValueError('Invalid run or non-printable character')
            row.extend([v] * n)
        if len(row) != 80:
            raise ValueError('Expected 80 characters per row')
        cells.append(row)
    return cells


def render(cells):
    font = bytes.fromhex(FONT.read_text(encoding='ascii'))
    if len(font) != 2048:
        raise ValueError('Wrong font ROM size')
    paths = [[] for _ in PALETTE]
    for y, row in enumerate(cells):
        for x, v in enumerate(row):
            px, py = 8*x, 16*y
            if v >> 12:
                paths[v >> 12].append(f'M{px} {py}h8v16h-8z')
    svg = ['<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 640 480" width="1280" height="960" shape-rendering="crispEdges">',
           '<title>BX71 text memory readback (not a monitor photograph)</title>',
           '<rect width="640" height="480" fill="black"/>']
    def flush():
        for colour, segs in zip(PALETTE, paths):
            if segs:
                svg.append(f'<path fill="#{colour}" d="{"".join(segs)}"/>')
                segs.clear()
    flush()
    for y, row in enumerate(cells):
        for x, v in enumerate(row):
            offsets = paths[(v >> 8) & 15]
            for dy in range(16):
                mask = font[(v & 127)*16 + dy]
                for dx in range(8):
                    if mask & (128 >> dx):
                        offsets.append(f'M{x*8+dx} {y*16+dy}h1v1h-1z')
    flush()
    return '\n'.join(svg + ['</svg>', ''])


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', default='COM14')
    parser.add_argument('--demo', action='store_true', help='Use the bare-metal HDMI demo instead of FreeRTOS')
    parser.add_argument('--log', type=Path, help='Read an already saved serial frame offline')
    parser.add_argument('output', type=Path, help='Destination SVG file')
    args = parser.parse_args()
    data = args.log.read_text(encoding='ascii') if args.log else capture(args.port, args.demo)
    cells = decode(data)
    args.output.write_text(render(cells), encoding='ascii')
    if not args.log:
        args.output.with_suffix('.txt').write_text('VRAM_BEGIN\n' + data.split('VRAM_BEGIN')[1].split('VRAM_END')[0].strip().replace('\r','') + '\nVRAM_END\n', encoding='ascii')
    print('\n'.join(''.join(chr(v & 255) for v in row).rstrip() for row in cells))
