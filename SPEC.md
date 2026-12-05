# HOMERA design specification (v1.0)

## 1. Function
Streaming retina. Input: 8-bit grayscale pixels in raster order, at most one per clock (`pix_valid` may have gaps).
Output: for every interior pixel (1 ≤ x ≤ W−2, 1 ≤ y ≤ H−2), one result with an ON and an OFF spike flag.
W and H are powers of two (32, 64, 128). No multipliers or dividers: shifts and adds only.

## 2. Datapath (per interior pixel)
| Stage | Biological analogue | Operation | Width |
|---|---|---|---|
| Centre-surround | outer plexiform layer | `sur = (3·(N+S+E+W) + NW+NE+SW+SE) >> 4`, `dog = C − sur` | 10-bit signed |
| Temporal high-pass | bipolar cells | `hpq = (dog << F) − lpq`; `lpq ← lpq + (hpq >>> K)`; `hp = hpq >>> F` (F=4, K=2) | lpq 14-bit signed, hp 11-bit signed |
| ON/OFF split | ON/OFF bipolar | `in_on = max(hp,0)`, `in_off = max(−hp,0)` | 12-bit |
| LIF | ganglion cells | `v ← sat4095(v − (v >> LEAK) + in)`; spike if `v ≥ th`, then `v ← 0` | 12-bit |

**Asymmetry:** `LEAK_ON = 2` (ON keeps 3/4 of its potential per frame), `LEAK_OFF = 1` (OFF keeps 1/2).
OFF therefore forgets faster and needs a sharper change to fire; ON integrates longer.

**Init frame** (first frame after reset, or `clear` = 1): `lpq = dog << F`, `v = 0`, no spikes, no threshold update.

## 3. Homeostatic controller (once per frame, after the last pixel)
With n = spikes of that pathway in the frame, band [R_MIN, R_MAX]:
- n > R_MAX → `th ← th + (th >> 3) + 1` (≈ +12.5 %)
- n < R_MIN → `th ← th − (th >> 4) − 1` (≈ −6.25 %)
- otherwise hold; then clamp to [TH_MIN, TH_MAX] = [8, 4095].

Raising faster than lowering prevents ringing.

| Switch | 0 | 1 |
|---|---|---|
| `sw_adapt` | fixed threshold `TH_FIX` (baseline); stored thresholds are kept | homeostatic thresholds |
| `sw_split` | one shared threshold driven by n_on + n_off against [2·R_MIN, 2·R_MAX] | separate ON and OFF thresholds (HOMERA) |

Switches and `clear` are sampled on the first pixel of each frame and travel with the data, so a frame is never mixed.

## 4. Micro-architecture
```
pixel ─► homera_window ─► homera_dog ─► [S1 reg] ─► homera_neuron ─► [S2 spike regs] ─► [S3 counters ─► homera_ctrl ─► th_on / th_off]
           (2 line buffers,                ▲               │
            3×3 taps, flags)        state RAM read    state RAM write
                                    (S0, sync)        (S1)  {lpq, v_on, v_off} = 38 bits × W·H
```
- Latency: 3 clocks from the pixel that completes a window to its spike output; `frame_done` and the
  new thresholds appear one clock after the frame's last spike (S3). The counter/controller stage is
  pipelined separately so the critical path is not RAM → neuron → counter → controller in one cycle.
- State RAM: simple dual-port block RAM, 38 bits × W·H (128×128: 622 kbit).
  Consecutive pixels never share an address, so there is no read-after-write hazard.
- Throughput: 1 pixel/clock. At 50 MHz, 128×128 frames could in principle run at about 3,000 fps.

## 5. Ports of `homera_top`
| Port | Dir | Meaning |
|---|---|---|
| `clk`, `rst` | in | clock, synchronous active-high reset |
| `pix_valid`, `pix[7:0]` | in | pixel stream |
| `sw_adapt`, `sw_split`, `clear` | in | mode switches (see §3) |
| `spk_valid`, `spk_on`, `spk_off`, `spk_x`, `spk_y` | out | one result per interior pixel |
| `frame_done` | out | 1-cycle pulse after the last pixel of a frame |
| `th_on`, `th_off` | out | stored thresholds (after this frame's update) |
| `n_on_last`, `n_off_last` | out | spike counts of the last frame |

## 6. Verification
1. **Unit tests:** `tb_homera_neuron` (hand cases + 20,000 random vs an independent reference), `tb_homera_ctrl` (13 hand cases).
2. **Golden model:** `homera_model.py` implements exactly the same integer arithmetic.
   `gen_vectors.py` makes the stimulus and the expected output; the testbench writes `rtl_out.txt`; `check.py` compares every line.
3. **Scenarios inside the golden tests:** mode switches mid-run, shared/split changes, `clear` mid-run, dimming, noise, low contrast,
   full-range random frames, random idle gaps between pixels and frames (t32), back-to-back frames (t128).
4. **Mutation check:** a deliberately wrong OFF leak in the RTL is caught by `check.py` at line 4.
