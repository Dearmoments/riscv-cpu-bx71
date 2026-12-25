"""Measure live BX71 FreeRTOS progress over USB UART (115200 8N1)."""
import argparse
import csv
import re
import time
from pathlib import Path
import serial

LOG = re.compile(r"\[RTOS\] ticks=(\d+) led=(\d+) frames=(\d+) jobs=(\d+) pi_micro=(\d+)")
STACK = re.compile(r"^(Heartbeat|Shell|HDMI|MonteCarlo)\s+(\w+)\s+(\d+)\s+(\d+)$")


def run(port, seconds, output):
    output.parent.mkdir(parents=True, exist_ok=True)
    samples, stacks, events = [], {}, []
    with serial.Serial(port, 115200, timeout=0.25) as link, \
            output.with_suffix(".txt").open("w", encoding="ascii") as raw, \
            output.with_suffix(".csv").open("w", newline="", encoding="ascii") as data:
        writer = csv.writer(data)
        writer.writerow(["elapsed_s", "ticks", "heartbeat", "frames", "jobs", "pi_micro"])
        link.reset_input_buffer()
        start = time.monotonic()
        # CRLF, backspace, multiple commands per packet and an overlong line.
        link.write(b"ix\x08nfo\r\nps\n" + b"x"*35 + b"\r\n")
        next_ps = 15
        while time.monotonic() - start < seconds:
            line = link.readline().decode("ascii").strip()
            if not line:
                continue
            raw.write(line + "\n")
            raw.flush()
            elapsed = time.monotonic() - start
            if re.search(r"FATAL|FAIL|UNEXPECTED_TRAP", line):
                raise RuntimeError(line)
            rec = LOG.search(line)
            if rec:
                sample = tuple(map(int, rec.groups()))
                if samples:
                    prev = samples[-1]
                    if not (200 <= sample[0] - prev[0] <= 205 and
                            all(a > b for a, b in zip(sample[1:4], prev[1:4]))):
                        raise RuntimeError(f"Stopped or missed task progress: {prev} -> {sample}")
                samples.append(sample)
                writer.writerow([f"{elapsed:.3f}", *sample])
                data.flush()
            rec = STACK.match(line)
            if rec:
                name, _, switches, free = rec.groups()
                stacks.setdefault(name, []).append((int(switches), int(free)))
            if "Line too long" in line or "INFO BX71" in line:
                events.append(line)
            if elapsed >= next_ps:
                next_ps += 15
                link.write(b"ps\r\n")
    if len(samples) < seconds - 2 or len(stacks) != 4 or len(events) != 2:
        raise RuntimeError(f"Missing telemetry or serial responses: {len(samples)} samples, {stacks}, {events}")
    if not any("Line too long" in e for e in events) or not any("INFO BX71" in e for e in events):
        raise RuntimeError(f"Serial parser failure: {events}")
    for name, records in stacks.items():
        if (len(records) < 2 or min(v for _, v in records) < 1 or
                not all(b[0] > a[0] for a, b in zip(records, records[1:]))):
            raise RuntimeError(f"{name} not scheduled or stack exhausted: {records}")
    print(f"PASS {len(samples)} reports, first {samples[0]}, last {samples[-1]}")
    print("Lowest free stack (words)", {n: min(v for _, v in r) for n, r in stacks.items()})


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--port", default="COM14")
    cli.add_argument("--seconds", type=int, default=120)
    cli.add_argument("output", type=Path, help="Output prefix for CSV and raw UART text")
    args = cli.parse_args()
    if args.seconds < 20:
        cli.error("Use at least 20 seconds to compare two ps responses")
    run(args.port, args.seconds, args.output)
