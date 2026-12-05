"""
HOMERA golden model (bit-exact reference for the Verilog).

HOMERA = HOMEostatic Retina with Asymmetric ON/OFF pathways.
Every operation here uses integers, shifts and adds only, exactly as the RTL does.
The model is vectorised over a batch of independent streams: arrays have shape (B, H, W).

Per frame, for every interior pixel (1 <= x <= W-2, 1 <= y <= H-2):
  1. Centre-surround (outer retina):
        sur = (3*(N+S+E+W) + (NW+NE+SW+SE)) >> 4
        dog = C - sur                                  (signed, -255..255)
  2. Temporal high-pass (bipolar), F fractional bits:
        hpq = (dog << F) - lpq
        lpq = lpq + (hpq >>> K)
        hp  = hpq >>> F                                (signed, about -510..510)
  3. ON/OFF split: in_on = max(hp, 0), in_off = max(-hp, 0)
  4. Leaky integrate-and-fire (ganglion), per pathway p:
        v = sat12(v - (v >> LEAK_p) + in_p)
        fire if v >= th_eff_p, then v = 0
After the frame, the threshold controller updates th_on / th_off (per pathway p):
     if   n_p > R_MAX: th_p += (th_p >> 3) + 1        (about +12.5 %)
     elif n_p < R_MIN: th_p -= (th_p >> 4) + 1        (about -6.25 %)
     then clamp to [TH_MIN, TH_MAX]
In shared mode one threshold is driven by n_on + n_off against 2*R_MIN, 2*R_MAX.

Init frame (first frame after reset, or when `clear` is set): lpq = dog << F,
v = 0, no spikes, controller does not update.

Switches (per frame):
  adapt : 0 -> effective threshold is TH_FIX for both pathways (baseline)
  split : 1 -> ON and OFF have separate thresholds and counters (HOMERA)
          0 -> one shared threshold driven by ON+OFF counts
"""
from dataclasses import dataclass, asdict
import numpy as np


@dataclass
class Params:
    W: int = 128
    H: int = 128
    F: int = 4            # fractional bits of the temporal low-pass state
    K: int = 2            # low-pass time constant = 2^K frames
    LEAK_ON: int = 2      # ON  membrane leak: v -= v >> LEAK_ON
    LEAK_OFF: int = 1     # OFF membrane leak (asymmetric: OFF forgets faster)
    TH_FIX: int = 40      # threshold used when adapt = 0
    TH_INIT: int = 40     # threshold after reset
    TH_MIN: int = 8
    TH_MAX: int = 4095
    R_MIN: int = 100      # per-pathway target band (spikes per frame)
    R_MAX: int = 400
    VMAX: int = 4095      # 12-bit membrane saturation

    def as_dict(self):
        return asdict(self)


def _sra(a, n):
    """Arithmetic shift right (floor), identical to Verilog >>> on signed values."""
    return a >> n


class Homera:
    def __init__(self, p: Params, B: int = 1):
        self.p, self.B = p, B
        H, W = p.H, p.W
        self.lpq = np.zeros((B, H, W), np.int64)
        self.von = np.zeros((B, H, W), np.int64)
        self.voff = np.zeros((B, H, W), np.int64)
        self.th_on = np.full(B, p.TH_INIT, np.int64)
        self.th_off = np.full(B, p.TH_INIT, np.int64)
        self.warm = np.zeros(B, bool)
        m = np.zeros((H, W), bool)
        m[1:H - 1, 1:W - 1] = True
        self.interior = m

    # ---------------- helpers ----------------
    def _dog(self, img):
        I = img.astype(np.int64)
        c = I[:, 1:-1, 1:-1]
        n, s = I[:, :-2, 1:-1], I[:, 2:, 1:-1]
        w, e = I[:, 1:-1, :-2], I[:, 1:-1, 2:]
        nw, ne = I[:, :-2, :-2], I[:, :-2, 2:]
        sw, se = I[:, 2:, :-2], I[:, 2:, 2:]
        sur = (3 * (n + s + e + w) + (nw + ne + sw + se)) >> 4
        dog = np.zeros_like(I)
        dog[:, 1:-1, 1:-1] = c - sur
        return dog

    def _ctrl(self, th, n, rmin, rmax):
        p = self.p
        up = n > rmax
        down = (~up) & (n < rmin)
        th = np.where(up, th + (th >> 3) + 1, np.where(down, th - (th >> 4) - 1, th))
        return np.clip(th, p.TH_MIN, p.TH_MAX)

    # ---------------- one frame ----------------
    def step(self, img, adapt=1, split=1, clear=0):
        """img: (B,H,W) uint8. Switches: scalars or (B,) arrays.
        Returns dict with fire maps (B,H,W) and per-stream statistics."""
        p, B = self.p, self.B
        bv = lambda v: np.broadcast_to(np.asarray(v, bool), (B,)).copy()
        adapt, split, clear = bv(adapt), bv(split), bv(clear)
        init = (~self.warm) | clear
        th_on_e = np.where(adapt, self.th_on, p.TH_FIX)
        th_off_e = np.where(adapt, np.where(split, self.th_off, self.th_on), p.TH_FIX)

        dog = self._dog(img)
        hpq = (dog << p.F) - self.lpq
        lp_new = self.lpq + _sra(hpq, p.K)
        hp = _sra(hpq, p.F)
        in_on = np.maximum(hp, 0)
        in_off = np.maximum(-hp, 0)
        non = np.minimum(self.von - (self.von >> p.LEAK_ON) + in_on, p.VMAX)
        noff = np.minimum(self.voff - (self.voff >> p.LEAK_OFF) + in_off, p.VMAX)
        ib = init[:, None, None]
        m = self.interior[None]
        f_on = (~ib) & m & (non >= th_on_e[:, None, None])
        f_off = (~ib) & m & (noff >= th_off_e[:, None, None])

        lp_init = dog << p.F
        self.lpq = np.where(m, np.where(ib, lp_init, lp_new), self.lpq)
        self.von = np.where(m, np.where(ib | f_on, 0, non), self.von)
        self.voff = np.where(m, np.where(ib | f_off, 0, noff), self.voff)

        n_on, n_off = f_on.sum((1, 2)), f_off.sum((1, 2))

        upd = adapt & ~init
        t_on_s = self._ctrl(self.th_on, n_on, p.R_MIN, p.R_MAX)
        t_off_s = self._ctrl(self.th_off, n_off, p.R_MIN, p.R_MAX)
        t_sh = self._ctrl(self.th_on, n_on + n_off, 2 * p.R_MIN, 2 * p.R_MAX)
        self.th_on = np.where(upd, np.where(split, t_on_s, t_sh), self.th_on)
        self.th_off = np.where(upd, np.where(split, t_off_s, t_sh), self.th_off)
        self.warm[:] = True
        return dict(on=f_on, off=f_off, n_on=n_on, n_off=n_off,
                    th_on_used=th_on_e, th_off_used=th_off_e,
                    th_on=self.th_on.copy(), th_off=self.th_off.copy())
