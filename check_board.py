"""Check the board's UART replies against the golden model.

    python check_board.py                      (after the tb_homera_board simulation)
    python check_board.py my_capture.bin       (raw bytes captured from the real board)

Default input: sim_data/t128/board_rx.txt (one hex byte per line, written by tb_homera_board).
Compares every result packet with frames of sim_data/t128/expected.txt:
thresholds, spike counts and every ON/OFF spike position.
"""
import os
import sys
import numpy as np
from homera_protocol import PacketReader, decode_result, PONG

ROOT = os.path.dirname(os.path.abspath(__file__))


def load_expected(path):
    frames = {}
    for line in open(path):
        p = line.split()
        if not p:
            continue
        if p[0] == "S":
            f, x, y, on, off = map(int, p[1:])
            fr = frames.setdefault(f, dict(on=np.zeros((128, 128), bool), off=np.zeros((128, 128), bool)))
            fr["on"][y, x] = bool(on)
            fr["off"][y, x] = bool(off)
        elif p[0] == "T":
            f, ton, toff, non, noff = map(int, p[1:])
            fr = frames.setdefault(f, dict(on=np.zeros((128, 128), bool), off=np.zeros((128, 128), bool)))
            fr.update(th_on=ton, th_off=toff, n_on=non, n_off=noff)
    return frames


def check_packets(packets, expected, verbose=True):
    results = [decode_result(p) for p in packets if p[2] == 0x81]
    ok = True
    for i, r in enumerate(results):
        e = expected[i]
        errs = []
        for k in ("th_on", "th_off", "n_on", "n_off"):
            if r[k] != e[k]:
                errs.append(f"{k}: board {r[k]} vs model {e[k]}")
        for k in ("on", "off"):
            d = np.argwhere(r[k] != e[k])
            if len(d):
                errs.append(f"{len(d)} {k.upper()} spikes differ, first at (x={d[0][1]}, y={d[0][0]})")
        if r["frame"] != i:
            errs.append(f"frame number {r['frame']} vs {i}")
        if errs:
            ok = False
            if verbose:
                print(f"  frame {i}: FAIL  " + "; ".join(errs))
        elif verbose:
            print(f"  frame {i}: PASS  th_on={r['th_on']} th_off={r['th_off']} "
                  f"spikes={r['n_on']}+{r['n_off']}")
    return ok, len(results)


if __name__ == "__main__":
    src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "sim_data", "t128", "board_rx.txt")
    if src.endswith(".txt"):
        data = bytes(int(l, 16) for l in open(src) if l.strip() and "x" not in l)
    else:
        data = open(src, "rb").read()
    pk = PacketReader().feed(data)
    print(f"{len(data)} bytes, {len(pk)} packets: " + " ".join(f"{p[2]:02x}" for p in pk[:8]) + (" ..." if len(pk) > 8 else ""))
    pong = any(p == PONG for p in pk)
    print("ping   :", "PASS (HOMERA answered)" if pong else "FAIL (no pong)")
    print("reset  :", "PASS" if any(p[2] == 0x83 for p in pk) else "FAIL (no reset reply)")
    exp = load_expected(os.path.join(ROOT, "sim_data", "t128", "expected.txt"))
    ok, n = check_packets(pk, exp)
    print(f"frames : {'PASS' if ok and n else 'FAIL'} - {n} frame(s) checked bit-exactly against the golden model")
    sys.exit(0 if (ok and n and pong) else 1)
