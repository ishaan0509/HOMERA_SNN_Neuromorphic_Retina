<div align="center">

# HOMERA
### HOMEostatic Retina with Asymmetric ON/OFF pathways

**A multiplier-free FPGA silicon retina whose spiking ON and OFF neurons regulate their own thresholds on chip**

![FPGA](https://img.shields.io/badge/FPGA-Artix--7%20XC7A35T-blue)
![Zynq](https://img.shields.io/badge/SoC-Zynq--7020%20PYNQ--Z2-blue)
![HDL](https://img.shields.io/badge/HDL-Verilog-orange)
![Tool](https://img.shields.io/badge/Vivado-2024.1%20%7C%202023.2-green)
![Verification](https://img.shields.io/badge/RTL%20vs%20Python-bit--exact-brightgreen)
![Hardware](https://img.shields.io/badge/Real%20hardware-bit--exact%20on%20PYNQ--Z2-brightgreen)

</div>

---

## Contents
1. [What is this?](#1-what-is-this)
2. [Why: the research gap](#2-why-the-research-gap)
3. [What is new in HOMERA](#3-what-is-new-in-homera)
4. [Architecture](#4-architecture)
5. [Board system (EDGE Artix-7)](#5-board-system-edge-artix-7)
   - 5A. [PYNQ-Z2 system and hardware results](#5a-pynq-z2-system-zynq-7020)
6. [Verification](#6-verification-how-we-know-it-is-correct)
7. [Results](#7-results)
8. [Hardware cost](#8-hardware-cost)
9. [Repository layout](#9-repository-layout)
10. [Quick start](#10-quick-start)
11. [Running on the board](#11-running-on-the-edge-artix-7-board)
   - 11A. [Running on the PYNQ-Z2](#11a-running-on-the-pynq-z2)
12. [Live app](#12-homera-live-app)
13. [Limitations and future work](#13-limitations-and-future-work)
14. [References](#14-references)

---

## 1. What is this?

Your eye works in bright sunlight and in a dim room because it keeps **re-tuning its own sensitivity**.
Most electronic "silicon retinas" don't: a pixel sends a spike when its brightness changes by more than a **fixed threshold**.
- **Dim scene:** almost no spikes, so the system goes blind.
- **Noisy scene:** a flood of spikes, so the next stage drowns in junk.

**HOMERA** is a retina on an FPGA that counts its own spikes every frame and **raises or lowers its threshold** to stay in a useful range.
It does this **separately for ON spikes** (a spot got brighter) and **OFF spikes** (a spot got darker).
The two pathways also **forget at different speeds**, as they do in real retinas.

| | |
|---|---|
| **Input** | 8-bit grayscale video, 128×128, one pixel per clock |
| **Output** | ON / OFF spikes per pixel, from leaky integrate-and-fire (LIF) neurons |
| **Arithmetic** | shifts and adds only: **no multipliers, 0 DSP slices** |
| **Targets** | AMD/Xilinx Artix-7 `xc7a35tftg256-1` (EDGE board, UART + VGA) and Zynq-7020 `xc7z020clg400-1` (PYNQ-Z2, AXI DMA + Python), both 50 MHz |
| **Verification** | Verilog output is **bit-exact** with a Python golden model (every spike, every threshold), in simulation **and on the real PYNQ-Z2 hardware** |

---

## 2. Why: the research gap

The starting point is the FPGA retina emulator of Phillip et al. [1]: a detailed retina model on an Artix-7 XC7A75T, at 128×128 and 200 fps.

1. **No output-rate control inside FPGA retina emulators.**
   Event cameras do regulate their event rate, by tuning biases from a host PC [2], [3] or inside the sensor [4].
   We did not find this inside an FPGA retina emulator, whose spikes feed a spiking neural network (SNN) directly.
2. **ON and OFF are treated as mirror images.**
   In biology, ON and OFF ganglion cells differ in speed, gain and adaptation [5]–[7]. The base emulator treats them symmetrically until the bipolar stage.
3. **Robustness is rarely measured after the retina.**
   Hardware retina papers usually report fidelity to a model, not whether the task that follows still works when the light changes.

> **Closest prior work, stated openly:** AEFSNN [8] adapts SNN thresholds with a homeostatic rule to filter event-camera noise, and SNNF [9] is an SNN noise filter for event sensors.
> Homeostasis is a classic neuroscience idea [10]. HOMERA does **not** claim that adaptive thresholds are new.

---

## 3. What is new in HOMERA

| Already exists | What HOMERA adds |
|---|---|
| FPGA retina emulators [1] | **On-chip self-regulation of the output spike rate**, with no PC in the loop |
| Event-rate control in sensors [2]–[4]; adaptive SNN filters [8] | **Separate ON and OFF controllers** plus **asymmetric leak**, with an ablation showing what each part contributes |
| Floating-point or multiplier-heavy retina models | **Multiplier-free** fixed-point datapath: 418 LUTs, 0 DSPs |
| Fidelity-only evaluation | **Downstream test**: digit accuracy under dim, low-contrast and noisy light |
| — | A **bit-exact verification chain**: Python model = Vivado simulation = real hardware (PYNQ-Z2 golden test: 40 frames, 64,666 spiking pixels, 0 mismatches) |

---

## 4. Architecture

![HOMERA pipeline](docs/images/fig_block.png)

```mermaid
flowchart LR
    A[Pixel in<br/>8-bit, raster] --> B[3x3 window<br/>2 line buffers]
    B --> C[Centre-surround<br/>DoG]
    C --> D[Temporal high-pass<br/>per-pixel state in BRAM]
    D -->|hp > 0| E[ON LIF<br/>leak v/4]
    D -->|hp < 0| F[OFF LIF<br/>leak v/2]
    E --> G[ON spikes]
    F --> H[OFF spikes]
    G --> I[Frame counters]
    H --> I
    I --> J[Homeostatic controller]
    J -->|th_on| E
    J -->|th_off| F
```

### 4.1 Datapath (per interior pixel)

| Stage | Biology | Operation (integers, shifts and adds only) | Width |
|---|---|---|---|
| Centre-surround | outer plexiform layer | `sur = (3·(N+S+E+W) + NW+NE+SW+SE) >> 4`, `dog = C − sur` | 10-bit signed |
| Temporal high-pass | bipolar cells | `hpq = (dog << 4) − lpq`; `lpq += hpq >>> 2`; `hp = hpq >>> 4` | state 14-bit signed |
| ON/OFF split | ON / OFF bipolar | `in_on = max(hp, 0)`, `in_off = max(−hp, 0)` | 12-bit |
| LIF neuron | ganglion cell | `v = sat(v − (v >> LEAK) + in)`; spike if `v ≥ th`, then `v = 0` | 12-bit |
| **Asymmetry** | ON/OFF differences [5]–[7] | `LEAK_ON = 2` (keeps ¾ per frame), `LEAK_OFF = 1` (keeps ½): OFF forgets faster | — |

### 4.2 Homeostatic controller (once per frame)

```
if   spikes > R_MAX :  th = th + (th >> 3) + 1     # about +12.5 %
elif spikes < R_MIN :  th = th - (th >> 4) - 1     # about  -6.25 %
th = clamp(th, 8, 4095)
```
Raising the threshold faster than lowering it keeps the loop from oscillating.

| Switch | 0 | 1 |
|---|---|---|
| `sw_adapt` | fixed threshold (baseline) | self-regulating thresholds |
| `sw_split` | one shared threshold (ON+OFF counts) | **separate ON and OFF thresholds (HOMERA)** |
| `clear` | — | re-initialise the pixel state on the next frame |

### 4.3 Micro-architecture

| Pipeline stage | What happens |
|---|---|
| **S0** | 3×3 window from two line buffers; state-RAM read issued |
| **S1** | neuron update, state written back to RAM `{lpq, v_on, v_off}` = 38 bits × 16,384 pixels |
| **S2** | registered spike outputs |
| **S3** | frame counters and threshold update (separate stage, so RAM → neuron → controller is never one clock cycle) |

- Throughput: **1 pixel per clock**. At 50 MHz that is about 3,000 frames/s at 128×128.
- Consecutive pixels never share a state address, so there is no read-after-write hazard.
- Full specification: [`SPEC.md`](SPEC.md).

---

## 5. Board system (EDGE Artix-7)

![Board system](docs/images/fig_system.png)

| Mode | How it works |
|---|---|
| **PC mode** (SW2 = 0) | The laptop sends 128×128 frames over USB-UART. After each frame, the board returns the ON/OFF spike maps, both thresholds and the spike counts. |
| **Demo mode** (SW2 = 1) | The board replays a stored image (a built-in cat, or one you uploaded) at about 30 fps. On-chip jitter, dimming, noise and low contrast are set by switches. |

The VGA output (640×480) shows the input, the spikes, and the threshold bars. This frame was captured from the board-level simulation:

<p align="center"><img src="docs/images/fig_vga_sim.png" width="560"></p>

<details>
<summary><b>Switch, button and LED map</b></summary>

| Control | Function |
|---|---|
| SW0 | adapt (self-regulation on) |
| SW1 | split ON/OFF thresholds |
| SW2 | demo mode |
| SW3 | 7-segment shows th_off (otherwise th_on) |
| SW5:4 | demo brightness 100 / 50 / 25 / 12.5 % |
| SW7:6 | demo noise off / ±8 / ±16 / ±32 |
| SW8 | demo low contrast |
| SW9 | demo: freeze the jitter (still image) |
| SW15:14 | UART baud: 00 = 115200, 01 = 921600, 10 = 2 M, 11 = 1 M |
| Centre button | reset everything |
| Top button | clear (re-initialise the retina) |
| LED0 / 1 / 2 / 3 | heartbeat / UART RX / UART TX / demo mode |
| LED4 / 5 / 6 / 7 | adapt / split / frame toggle / host control |
| LED15:8 | spike-count bar (log scale) |
</details>

<details>
<summary><b>UART protocol</b></summary>

| Direction | Bytes | Meaning |
|---|---|---|
| PC → board | `A5 5A 01 ctrl` + 16,384 pixels | one frame (ctrl bit7 = use bits 0 adapt, 1 split, 2 clear) |
| PC → board | `A5 5A 02` | reset the retina |
| PC → board | `A5 5A 03` | ping |
| board → PC | `5A A5 81 frame ctrl th_on(2) th_off(2) n_on(2) n_off(2)` + 2048 B ON map + 2048 B OFF map + XOR | frame result (4,110 bytes) |
| board → PC | `5A A5 82` / `5A A5 83` | image stored / reset done |
| board → PC | `5A A5 84 'HOMERA' 80 01` | reply to ping |
</details>


---

## 5A. PYNQ-Z2 system (Zynq-7020)

On the PYNQ-Z2 the retina sits in the FPGA fabric (PL) and is driven from Python on the on-chip ARM processor (PS).
The PC only shows the JupyterLab page in a browser; everything runs on the board.

![PYNQ-Z2 system](docs/images/fig_pynq_system.png)

| Part | What it does |
|---|---|
| `homera_axis.v` | AXI wrapper around the unchanged retina core: AXI-Stream in (8-bit pixels), AXI-Stream out (one byte `{ON, OFF}` per interior pixel, 126×126 per frame), 64-deep output FIFO, AXI-Lite registers |
| AXI DMA | moves frames from DDR into HOMERA (MM2S) and spike maps back to DDR (S2MM); interrupts unused, the driver polls |
| `homera_driver.py` | `HomeraFPGA` class: `frame()`, `batch()`, `reset()`, `status()` |
| `homera_pynq.ipynb` | golden test, live demo with sliders and software twin, plots, speed test, saving results |

<details>
<summary><b>Register map (AXI-Lite)</b></summary>

| Offset | Name | Meaning |
|---|---|---|
| 0x00 | CTRL | bit0 adapt, bit1 split, bit2 clear, bit31 soft reset |
| 0x04 | FRAMES | frames processed since reset |
| 0x08 | TH | `th_on` [11:0], `th_off` [27:16] |
| 0x0C | COUNTS | `n_on` [14:0], `n_off` [30:16] of the last frame |
| 0x10 | ID | `0x484F4D52` = "HOMR" |
| 0x14 | VERSION | `0x00010000` |
| 0x18 | SIZE | `{H, W}` = 128, 128 |
| 0x1C | BATCH | frames per DMA transfer (TLAST after N frames) |
</details>

The Vivado block design built by `pynq/build_pynq.tcl`:

![Block design](docs/images/fig_pynq_bd.png)

### 5A.1 Results on the real board

| Test | Result |
|---|---|
| **Golden test on hardware** (same 40-frame cat video as simulation, with mode switches and a clear) | **PASS**: 64,666 spiking pixels, every frame bit-exact |
| Live demo, 240 frames across normal, dim, noisy, adapt off/on | **240 / 240 frames bit-exact** with the software twin |
| Proof that the FPGA makes the spikes | ID register reads `HOMR`; hardware frame counter and thresholds match the display; after loading PYNQ's `base.bit`, `homera_0` is absent |
| Throughput, 64 frames per DMA transfer | **1,052 frames/s** end-to-end (theoretical pixel-rate limit 50 MHz / 16,384 ≈ 3,050 frames/s) |
| Throughput, one frame per Python call | 386 frames/s (per-call overhead ≈ 1.6 ms) |
| Same model in NumPy on the ARM Cortex-A9 (650 MHz) | 29.9 frames/s, so the FPGA batch mode is **35× faster** |

![PYNQ demo](docs/images/fig_pynq_demo.png)

**A**: normal light, HOMERA settles at th 22/17. **B**: 30 % brightness with a fixed threshold: **zero spikes**.
**C**: same dim scene, HOMERA lowers its thresholds to the floor (8) and the eyes, nose and fur come back.
**D**: dim with noise σ = 4: the rate is restored, but at a low threshold noise fires as easily as edges (see Limitations).

![PYNQ trace](docs/images/fig_pynq_trace.png)

Hardware trace over 240 frames (grey = adapt off). Every adapt-off block drops to 0 spikes; turning adapt on restores the rate.
When the light steps up about 3× (frame 180) the rate overshoots about 5× and is back in the band within about 8 frames.
The threshold rises in steps of about 1/8 and falls in steps of about 1/16, so light adaptation is quicker per step than dark adaptation.
ON and OFF settle at different thresholds (22 vs 17) because each pathway has its own controller and leak.

---

## 6. Verification: how we know it is correct

![Verification flow](docs/images/fig_verify.png)

The design is written twice: once in Python ([`homera_model.py`](homera_model.py)) and once in Verilog.
Both process the same input, and **every spike (frame, x, y, ON/OFF) and every threshold must be identical**.

| Test | Where run | Result |
|---|---|---|
| Neuron unit test: 11 hand-calculated cases + 20,000 random cases | Vivado 2024.1 xsim | ALL PASSED |
| Controller unit test: 13 hand-calculated cases (band edges, clamps) | Vivado xsim | ALL PASSED |
| Full retina 32×32, 90 frames, random gaps in the pixel stream | Vivado xsim | PASS: 15,117 spikes identical |
| Full retina 128×128 cat video, 40 frames, mode switches | Vivado xsim | PASS: 64,666 spikes identical |
| Mutation check: wrong OFF leak injected on purpose | Icarus | caught at line 4 (the checker works) |
| Board top: ping, reset, 3 frames over a 2 Mbaud UART | Icarus | PASS, bit-exact replies |
| Live app vs. simulated board: golden test + live frames | Python | 40/40 and 460/460 bit-exact |
| Real hardware golden test, 40 frames over AXI DMA | **PYNQ-Z2 (Zynq-7020)** | **PASS: 64,666 spiking pixels identical** |
| AXI wrapper TB: random input gaps and output back-pressure | Vivado xsim | PASS: 40 frames bit-exact |
| Live demo on the board vs software twin | PYNQ-Z2 | 240 / 240 frames bit-exact |
| Real board golden test over UART | EDGE Artix-7 | *pending (board not yet connected)* |

---

## 7. Results

### 7.1 A classifier keeps working when the light changes
MNIST digits [11] are turned into short jittered videos, the way N-MNIST was made [12], and fed to a 32×32 HOMERA.
A linear readout on spike counts is trained on **normal light only**, then tested under other conditions.
The test used 12,000 training and 6,000 test digits, with 3 seeds.

![MNIST accuracy](docs/images/fig_mnist_accuracy.png)

| Design | Normal | Dim (30 %) | Low contrast | Noisy (σ=20) | Dim + noisy |
|---|---|---|---|---|---|
| Best fixed threshold (25) | 88.4 | 11.5 | 12.6 | 12.3 | 11.8 |
| Adaptive, shared, symmetric leak | 87.3 | 53.5 | 63.9 | 30.3 | 15.9 |
| Adaptive, shared, asymmetric leak | 87.4 | 62.6 | 71.0 | 37.7 | 21.0 |
| Adaptive, split, symmetric leak | 87.5 | 56.7 | 66.2 | 31.8 | 16.8 |
| **HOMERA (split + asymmetric)** | 87.4 | **64.0** | **72.2** | **41.0** | **24.7** |

Both ideas help. The asymmetric leak adds **+7 to +9 points**, and the split thresholds add **+1.4 to +3.7 points**. The cost is about 1 point under normal light.

![Ablation](docs/images/fig_ablation.png)

### 7.2 Spike-rate regulation (128×128 cat video)
![Rate regulation](docs/images/fig_rate_regulation.png)

A fixed threshold drops about **10×** in dim light and floods about **6×** under noise. HOMERA keeps its spike rate near its target band.

<p align="center"><img src="docs/images/fig_spike_images.png" width="560"></p>

| Edge quality (F1) | Normal | Dim | Low contrast | Noisy |
|---|---|---|---|---|
| Fixed threshold (best on normal) | 67.6 | 16.2 | 22.0 | 29.7 (7,730 spikes/frame) |
| **HOMERA** | 67.3 | **33.6** | **35.2** | 28.6 (1,322 spikes/frame) |

### 7.3 Bit-width study
A single fractional bit in the temporal filter (F = 1) gives the same accuracy as F = 4 or F = 6. That means 3 bits per pixel could be saved.

All numbers are in [`RESULTS.md`](RESULTS.md) and `results/*.json`.

---

## 8. Hardware cost
Vivado 2024.1, `xc7a35tftg256-1`, fully implemented.

| | Retina core 128×128 | Full board design | Base paper [1] (XC7A75T) |
|---|---|---|---|
| LUTs | **418** (2 %) | 1,097 (5 %) | 3,720 |
| Flip-flops | 277 | 862 | 3,711 |
| Block RAM (36 Kb) | 19.5 | 27.5 (55 %) | 98.5 |
| DSP slices | **0** | 0 | — |
| Timing at 50 MHz | met, +3.9 ns (about 62 MHz max) | met, +4.9 ns | 83 MHz max |
| Power (Vivado estimate) | 0.124 W | 0.110 W | — |
| DRC | — | 0 violations | — |

**PYNQ-Z2** (Vivado 2023.2, `xc7z020clg400-1`, fully implemented):

| | HOMERA core + AXI wrapper | AXI DMA | Interconnects + reset | Whole overlay |
|---|---|---|---|---|
| LUTs | **557** (1.0 %) | 1,257 | 1,489 | 3,303 (6.2 %) |
| Flip-flops | **411** (0.4 %) | 1,803 | 1,810 | 4,024 (3.8 %) |
| LUTRAM | 20 (output FIFO) | 8 | 10 | 38 |
| Block RAM (36 Kb) | **19.5** (13.9 %) | 2 | 0 | 21.5 (15.4 %) |
| DSP slices | **0** | 0 | 0 | 0 |

- Timing at 50 MHz: **met**, setup slack +3.951 ns, hold slack +0.031 ns, 0 failing endpoints of 11,730.
- Power (vectorless, medium confidence): 1.424 W total, of which **1.256 W is the ARM processor system**; the PL logic adds about **31 mW** dynamic (BRAM 18, clocks 8, signals 3, logic 2 mW).
- DRC: 0 errors; 4 warnings and 2 advisories, all inside the vendor AXI DMA IP (unused FIFO status nets, LUT-pin notices).
- The AXI wrapper costs +139 LUTs and +134 FFs over the bare core.
- BRAM limits the frame size: 38 bits of state per pixel means 320×240 fits (≈ 81 BRAM36 of 140), 640×480 does not.

> The base paper's retina model is richer (Gaussian filters, contrast gain control).
> The fair claim is *a simpler retina with on-chip self-regulation at a fraction of the resources*, not a better retina.

---

## 9. Repository layout
```
HOMERA_SNN_Neuromorphic_Retina/
├── Neuromorphic_SNN.srcs/
│   ├── sources_1/new/        RTL
│   │   ├── homera_top.v          retina core (top of the verified core)
│   │   ├── homera_window.v       line buffers + 3x3 window + frame flags
│   │   ├── homera_neuron.v       centre-surround, temporal high-pass, ON/OFF LIF
│   │   ├── homera_ctrl.v         homeostatic threshold rule
│   │   ├── homera_state_ram.v    per-pixel state memory (block RAM)
│   │   ├── homera_board_top.v    board top: UART protocol, demo generator, LEDs
│   │   ├── homera_uart.v         UART RX/TX, run-time baud
│   │   ├── homera_display.v      VGA 640x480 + 7-segment
│   │   ├── homera_axis.v         AXI-Stream / AXI-Lite wrapper (PYNQ)
│   │   └── homera_cat128.mem     built-in demo image
│   ├── sim_1/new/            testbenches (neuron, ctrl, 32x32, 128x128, board, axis)
│   └── constrs_1/new/        homera_board.xdc (EDGE pins), homera_timing.xdc
├── Neuromorphic_SNN.xpr      Vivado project
├── scripts/                  setup_project / run_all_sims / run_reports / build_board / program_board (.tcl)
├── homera_model.py           bit-exact Python golden model
├── gen_vectors.py, check.py  make test vectors, compare RTL output
├── homera_live.py            live UART app (with a simulated board)
├── homera_protocol.py        UART packet format
├── check_board.py            check board replies against the model
├── exp_mnist.py, exp_video.py, exp_bits.py, make_figures.py   experiments
├── stimuli.py                image -> jittered video under lighting conditions
├── homera_board_top.bit      ready-to-load bitstream (EDGE)
├── pynq/                     PYNQ-Z2 version
│   ├── build_pynq.tcl            one-command Vivado 2023.2 build (PS + DMA + HOMERA)
│   ├── board_files/pynq-z2/      board definition (from XilinxBoardStore)
│   ├── board/                    copy this folder to the board
│   │   ├── homera.bit / homera.hwh   overlay
│   │   ├── homera_driver.py          HomeraFPGA driver
│   │   ├── homera_pynq.ipynb         notebook: golden test, live demo, speed test
│   │   └── homera_model.py, stimuli.py, data/, golden/
│   ├── make_notebook.py          regenerates the notebook
│   └── README_PYNQ.md            step-by-step, troubleshooting
├── sim_data/                 golden test vectors (t32, t128)
├── data/                     MNIST copy, cat image
├── results/  reports/        experiment results, Vivado reports
├── docs/images/              figures used in this README
├── HOMERA_Guide_and_Explainer.pdf   16-page guide + explainer
├── SPEC.md  RESULTS.md
```

---

## 10. Quick start

**Requirements:** Vivado 2024.1 (any recent version should work), Python 3.9+.
```
pip install numpy scipy scikit-learn matplotlib pillow pyserial
```
Clone to `C:\VivadoProjects\Neuromorphic_SNN`, because the testbenches read their test vectors from that path.
For a different path, edit the `DIR` parameter in `tb_homera_32.v`, `tb_homera_128.v` and `tb_homera_board.v`.

**Simulate in Vivado** (Tcl Console, project open):
```tcl
source C:/VivadoProjects/Neuromorphic_SNN/scripts/setup_project.tcl
source C:/VivadoProjects/Neuromorphic_SNN/scripts/run_all_sims.tcl
```
Then compare with the golden model:
```
python check.py          # -> [t128] PASS ... [t32] PASS ...
```

**Regenerate test vectors or re-run the experiments:**
```
python gen_vectors.py
python exp_video.py       # seconds
python exp_mnist.py       # about 15 minutes
python make_figures.py
```

**Build the board bitstream:**
```tcl
source C:/VivadoProjects/Neuromorphic_SNN/scripts/build_board.tcl
```

---

## 11. Running on the EDGE Artix-7 board
1. Put all slide switches down. Connect a VGA monitor and the USB (JTAG/UART) cable, then power on.
2. Program the board: Vivado → Hardware Manager → Open Target → Program Device → `homera_board_top.bit`
   (or `source scripts/program_board.tcl`).
3. **Check:** LED0 blinks, the 7-segment shows `0040`, and the VGA shows grey panel frames with an orange square.
4. **Demo mode:** SW0, SW1, SW2 up. The cat appears with its spikes. Dim it with SW5:4 = 11, then flip SW0 to watch the self-regulation.
5. **PC mode:** SW2 down. Run `python homera_live.py`, choose the COM port at 115200, then **Run 40-frame golden test**.

The full step-by-step procedure and troubleshooting table are in [`HOMERA_Guide_and_Explainer.pdf`](HOMERA_Guide_and_Explainer.pdf).

---

## 11A. Running on the PYNQ-Z2
1. Flash a PYNQ v3.0 image to the SD card, set the boot jumper to **SD**, connect Ethernet and power. Set the PC's Ethernet to a static IP `192.168.2.1`; the board is at `192.168.2.99`.
2. Build the overlay in **Vivado 2023.2** (Tcl Console, about 10–15 minutes):
   ```tcl
   source C:/VivadoProjects/Neuromorphic_SNN/pynq/build_pynq.tcl
   ```
   It ends with `HOMERA PYNQ OVERLAY READY` and writes `pynq/board/homera.bit` and `homera.hwh`.
3. Copy the folder to the board (password `xilinx`):
   ```
   scp -r pynq/board xilinx@192.168.2.99:/home/xilinx/jupyter_notebooks/homera
   ```
4. Open `http://192.168.2.99:9090/lab` → `homera/homera_pynq.ipynb` → **Run → Run All Cells**. Cell 2 must print `GOLDEN TEST: PASS`.
5. Live demo: **Dim**, untick **Adapt**, **Run** (black); tick **Adapt**, **Run** (edges return).

Details, register map and troubleshooting: [`pynq/README_PYNQ.md`](pynq/README_PYNQ.md).

---

## 12. HOMERA Live app
```
python homera_live.py
```
- Send a cat, an MNIST digit, shapes or **your own image** to the board.
- Change brightness, contrast and noise with sliders, and switch adapt/split on and off.
- See the board's spikes next to a **software twin**. Every frame is checked bit by bit.
- **Run the 40-frame golden test** on the real board.
- Choose **SIMULATED BOARD** to try everything without hardware.

![HOMERA Live](docs/images/fig_ui.png)

---

## 13. Limitations and future work
- HOMERA **controls how many spikes fire, not which ones**. In dim, noisy scenes it restores the rate, but at a low threshold noise fires as easily as edges (PYNQ panel D). It does not remove noise; under heavy noise it keeps the same quality with 6× fewer spikes. A signal-aware controller or a spatio-temporal noise filter is the next step.
- In very dim light the thresholds hit the floor `TH_MIN = 8` and the rate stays slightly below the band. The floor is deliberate: it stops the retina firing on pure noise.
- After a noisy phase the threshold recovers slowly (about 12 frames). The recovery-speed vs. stability trade-off needs tuning.
- The lighting changes are synthetic (gain, contrast and Gaussian noise on jittered still images). Real camera data (OV7670) is planned.
- The readout is a linear classifier on spike counts, not a trained SNN. The claim is robustness, not state-of-the-art accuracy.
- The retina is simpler than [1] (no contrast gain control stage).
- Power figures are Vivado vectorless estimates, not measurements.
- Hardware verification is done on the PYNQ-Z2; the EDGE Artix-7 UART golden test is still pending.
- The per-pixel state in BRAM limits the frame size (640×480 would need external memory or fewer state bits).

---

## 14. References
1. P. Phillip, P. K. Nath, K. Jainwal, A. van Schaik, C. S. Thakur, "Neuromorphic Retina: An FPGA-based Emulator," arXiv:2501.08943, 2025.
2. T. Delbruck, R. Graca, M. Paluch, "Feedback control of event cameras," arXiv:2105.00409, 2021.
3. G. B. Nair, M. Milford, T. Fischer, "Enhancing Visual Place Recognition via Fast and Slow Adaptive Biasing in Event Cameras," arXiv:2403.16425, 2024.
4. R. Berner, C. Brändli, M. Zannoni, "Data rate control for event-based vision sensor," U.S. Patent 10,715,750, 2020.
5. E. J. Chichilnisky, R. S. Kalmar, "Functional asymmetries in ON and OFF ganglion cells of primate retina," J. Neurosci., 22(7):2737–2747, 2002.
6. S. Ravi, D. Ahn, M. Greschner, E. J. Chichilnisky, G. D. Field, "Pathway-specific asymmetries between ON and OFF visual signals," J. Neurosci., 2018.
7. C. Pandarinath, J. D. Victor, S. Nirenberg, "Symmetry breakdown in the ON and OFF pathways of the retina at night," J. Neurosci., 30(30):10006–10014, 2010.
8. Y. Ren et al., "AEFSNN: Adaptive Filtering Spiking Neural Network for Event-Based Sensors," Applied Sciences, 16(4):2073, 2026.
9. Y. Yang, P. K. Gopalakrishnan, C. C. Hong, A. Basu, "SNNF: An SNN-based Near-Sensor Noise Filter for Dynamic Vision Sensors," arXiv:2605.01937, 2026.
10. G. G. Turrigiano, "Homeostatic plasticity in neuronal networks: the more things change, the more they stay the same," Trends Neurosci., 22:221–227, 1999.
11. Y. LeCun, L. Bottou, Y. Bengio, P. Haffner, "Gradient-based learning applied to document recognition," Proc. IEEE, 86(11):2278–2324, 1998.
12. G. Orchard, A. Jayawant, G. K. Cohen, N. Thakor, "Converting static image datasets to spiking neuromorphic datasets using saccades," Front. Neurosci., 9:437, 2015.
13. P. Lichtsteiner, C. Posch, T. Delbruck, "A 128×128 120 dB 15 µs latency asynchronous temporal contrast vision sensor," IEEE JSSC, 43(2):566–576, 2008.
14. G. Gallego et al., "Event-based Vision: A Survey," IEEE TPAMI, 44(1):154–180, 2022.

The complete list of 21 references is in the PDF.
MNIST data © Y. LeCun and C. Cortes (copy in `data/mnist.npz`). The demo image is the public-domain "chelsea" cat from scikit-image.
Board pin locations are from the EDGE Artix-7 XDC pin details (allaboutfpga.com).

---

<div align="center">

**Ishaan Vaidya** · B.Tech Electronics & Telecommunication · Sardar Patel Institute of Technology, Mumbai

</div>
