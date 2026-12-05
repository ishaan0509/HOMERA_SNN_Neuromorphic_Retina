# HOMERA — HOMEostatic Retina with Asymmetric ON/OFF pathways

A multiplier-free FPGA silicon retina whose ON and OFF ganglion pathways each regulate their own spike threshold on chip.
Target: Artix-7 `xc7a35tftg256-1` (EDGE Artix-7 board, 50 MHz clock).

## Folder layout

| Where | What |
|---|---|
| `Neuromorphic_SNN.srcs/sources_1/new/` | RTL: `homera_top.v`, `homera_window.v`, `homera_neuron.v` (also contains `homera_dog`), `homera_ctrl.v`, `homera_state_ram.v` |
| `Neuromorphic_SNN.srcs/sim_1/new/` | Testbenches: `tb_homera_neuron.v`, `tb_homera_ctrl.v`, `tb_homera_32.v`, `tb_homera_128.v`, `homera_tb_golden.v` |
| `Neuromorphic_SNN.srcs/constrs_1/new/` | `homera_timing.xdc` (50 MHz clock) |
| `scripts/` | Vivado Tcl: `setup_project.tcl`, `run_all_sims.tcl`, `run_reports.tcl` |
| project folder (here) | Python: golden model, vector generator, checker, experiments |
| `sim_data/` | Test vectors (`t32`, `t128`) and the RTL output after simulation |
| `data/` | MNIST and the cat image used by the experiments |
| `results/` | Experiment results (`.json`) and figures (`.png`) |
| `SPEC.md` | Full design specification |

## One-time setup
1. Python packages (in a command prompt):
   `pip install numpy scipy scikit-learn matplotlib`
2. In Vivado, with the project open, type in the Tcl Console:
   `source C:/VivadoProjects/Neuromorphic_SNN/scripts/setup_project.tcl`
   This adds all files, sets `homera_top` as the design top and `tb_homera_32` as the simulation top.
   It also removes the two `test_dont_touch` files from the project; they stay on disk.

## Step 1: generate the test vectors (Python)
```
cd C:\VivadoProjects\Neuromorphic_SNN
python gen_vectors.py
```
This writes `sim_data/t32` and `sim_data/t128`. They are already included, so you only need this if you change something.

## Step 2: simulate in Vivado
**GUI, one test:** Flow Navigator → Simulation → *Run Behavioral Simulation*. It runs to the end by itself.
To change the test: Sources → Simulation Sources → right-click a testbench → *Set as Top*.

| Testbench | What it proves | Pass message |
|---|---|---|
| `tb_homera_neuron` | Neuron maths: 11 hand-calculated cases + 20,000 random cases | `ALL PASSED` in the Tcl Console |
| `tb_homera_ctrl` | Threshold rule incl. band edges and clamps (13 cases) | `ALL PASSED` |
| `tb_homera_32` | Whole retina, 32×32, 90 frames, random gaps in the pixel stream | run `check.py` |
| `tb_homera_128` | Whole retina, 128×128 cat video, 40 frames | run `check.py` |

**All four at once:** `source C:/VivadoProjects/Neuromorphic_SNN/scripts/run_all_sims.tcl`

## Step 3: check the golden tests (Python)
```
python check.py
```
Expected: `[t128] PASS ...` and `[t32] PASS ...` — every spike and every threshold matches the Python model exactly.
If anything differs, it prints the first mismatching line.

## Step 4: hardware reports (utilisation, timing, power)
Either in the GUI (*Run Synthesis*, then *Run Implementation*, then *Open Implemented Design → Report Utilization / Timing / Power*),
or for clean core-only numbers at 32×32 and 128×128, in a command prompt:
```
cd C:\VivadoProjects\Neuromorphic_SNN
vivado -mode batch -source scripts/run_reports.tcl
```
Reports go to `reports/`. Do **not** generate a bitstream yet; board pins are not assigned.

## Step 5: experiments (Python, optional, slow)
| Command | What | Time |
|---|---|---|
| `python exp_video.py` | Rate regulation and edge precision/recall on the 128×128 cat video | seconds |
| `python exp_mnist.py` | Classifier accuracy under changed lighting, 3 seeds, all ablations | ~15 min |
| `python exp_bits.py` | Fractional-bit study | ~5 min |
| `python make_figures.py` | Paper figures from the results | seconds |

Results from our run are already in `results/`.

## Board stage (EDGE Artix-7) - added 3 Dec 2026
Full step-by-step guide: **HOMERA_Guide_and_Explainer.pdf** (Part A).
- Bitstream (built, timing met, 0 DRC): `homera_board_top.bit`
- Program: Hardware Manager -> Program Device, or `source scripts/program_board.tcl`
- Rebuild: `source scripts/build_board.tcl`
- Live app: `pip install numpy pillow pyserial` then `python homera_live.py`
  (choose "SIMULATED BOARD" to try it without hardware)
- Check raw board replies: `python check_board.py capture.bin`
