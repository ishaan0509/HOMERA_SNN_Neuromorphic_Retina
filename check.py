"""Compare the RTL output with the golden model.

    python check.py t32          (or t128, or 'all')
    python check.py t128 rtl_out_axis.txt      (AXI wrapper test output)

Reads sim_data/<test>/expected.txt and sim_data/<test>/rtl_out.txt.
Prints PASS, or the first mismatching line with a plain-language hint.
"""
import os
import sys

ROOT = os.path.dirname(os.path.abspath(__file__))
HINT = {"P": "parameter values differ between the testbench and gen_vectors.py",
        "S": "a spike differs (frame, x, y, on, off)",
        "T": "a per-frame summary differs (frame, th_on, th_off, n_on, n_off)"}


def check(name, out="rtl_out.txt"):
    d = os.path.join(ROOT, "sim_data", name)
    exp_f, rtl_f = os.path.join(d, "expected.txt"), os.path.join(d, out)
    if not os.path.exists(rtl_f):
        print(f"[{name}] {out} not found - run the simulation first")
        return False
    exp = [l.strip() for l in open(exp_f) if l.strip()]
    rtl = [l.strip() for l in open(rtl_f) if l.strip()]
    for i, (e, r) in enumerate(zip(exp, rtl)):
        if e != r:
            print(f"[{name}] FAIL at line {i + 1}: {HINT.get(e[0], '')}")
            print(f"    expected (Python): {e}")
            print(f"    got      (RTL)   : {r}")
            return False
    if len(exp) != len(rtl):
        print(f"[{name}] FAIL: expected {len(exp)} lines, RTL printed {len(rtl)}"
              " (simulation stopped early, or extra spikes at the end)")
        return False
    nsp = sum(l[0] == "S" for l in exp)
    nfr = sum(l[0] == "T" for l in exp)
    print(f"[{name}] PASS - {nfr} frames, {nsp} spikes, every line identical")
    return True


if __name__ == "__main__":
    if len(sys.argv) == 3:                       # python check.py t128 rtl_out_axis.txt
        sys.exit(0 if check(sys.argv[1], sys.argv[2]) else 1)
    tests = sys.argv[1:] or ["all"]
    if tests == ["all"]:
        tests = sorted(t for t in os.listdir(os.path.join(ROOT, "sim_data"))
                       if os.path.isdir(os.path.join(ROOT, "sim_data", t)))
    ok = all([check(t) for t in tests])
    sys.exit(0 if ok else 1)
