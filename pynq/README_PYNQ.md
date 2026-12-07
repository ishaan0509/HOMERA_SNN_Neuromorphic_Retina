# HOMERA on PYNQ-Z2

The verified HOMERA retina core runs in the FPGA fabric of the Zynq-7020, wrapped with AXI interfaces:

```
ARM (Linux, Python, Jupyter)  ->  DDR  ->  AXI DMA (MM2S)  ->  homera_axis (retina)  ->  AXI DMA (S2MM)  ->  DDR
                              <-  AXI4-Lite registers (mode, thresholds, spike counts)
```

## What is in this folder

| File | Purpose |
|---|---|
| `build_pynq.tcl` | One-command Vivado build: Zynq + AXI DMA + HOMERA, then bitstream. Writes `board/homera.bit` and `board/homera.hwh` |
| `board_files/pynq-z2/` | Official PYNQ-Z2 board files (AMD XilinxBoardStore), so Vivado sets up the processor and DDR correctly |
| `board/` | **Everything the board needs**: notebook, driver, golden model, golden test data, images |
| `board/homera_pynq.ipynb` | Notebook: golden test, live demo, speed test, saving results |
| `board/homera_driver.py` | Python driver for the overlay (DMA and registers) |
| `make_notebook.py` | Regenerates the notebook (only if you change it) |

RTL: `Neuromorphic_SNN.srcs/sources_1/new/homera_axis.v` (AXI wrapper around the unchanged core).
Test: `Neuromorphic_SNN.srcs/sim_1/new/tb_homera_axis.v`. The 40-frame golden video goes in through AXI-Stream with random gaps and comes out with random back-pressure: **PASS, bit-exact** (`check.py t128 rtl_out_axis.txt`).

## Registers of `homera_0`

| Offset | Name | Meaning |
|---|---|---|
| 0x00 | CTRL | bit0 adapt, bit1 split, bit2 clear, bit31 soft reset |
| 0x04 | FRAMES | frames finished since reset |
| 0x08 | TH | [27:16] th_off, [11:0] th_on |
| 0x0C | COUNTS | [30:16] OFF spikes, [14:0] ON spikes (last frame) |
| 0x10 | ID | 0x484F4D52 ("HOMR") |
| 0x14 | VERSION | 0x00010000 |
| 0x18 | SIZE | [31:16] H, [15:0] W |
| 0x1C | BATCH | frames per DMA transfer (TLAST every BATCH frames) |

Stream format: 16,384 pixel bytes in per frame; 15,876 bytes out per frame (one per interior pixel, bit1 = ON, bit0 = OFF).

## Steps

### 1. Build the overlay (PC, Vivado 2023.2, 10-15 min)
Open Vivado 2023.2 (no project needed). In the **Tcl Console** at the bottom:
```
source C:/VivadoProjects/Neuromorphic_SNN/pynq/build_pynq.tcl
```
It ends with `HOMERA PYNQ OVERLAY READY`. You now have `pynq\board\homera.bit` and `pynq\board\homera.hwh`.

### 2. Copy the board folder to the PYNQ-Z2 (PC Command Prompt)
```
scp -r C:\VivadoProjects\Neuromorphic_SNN\pynq\board xilinx@192.168.2.99:/home/xilinx/jupyter_notebooks/homera
```
The first time, type `yes` to trust the board, then the password `xilinx`.
To update only the overlay later:
```
scp C:\VivadoProjects\Neuromorphic_SNN\pynq\board\homera.bit C:\VivadoProjects\Neuromorphic_SNN\pynq\board\homera.hwh xilinx@192.168.2.99:/home/xilinx/jupyter_notebooks/homera/
```

### 3. Run it (browser)
Open http://192.168.2.99:9090/lab, then the `homera` folder, then `homera_pynq.ipynb`. Use **Run -> Run All Cells**.

**Expected:**
- Cell 1: `HOMERA overlay loaded, ID register OK`
- Cell 2: `GOLDEN TEST: PASS - all frames bit-exact with the Python model`
- Cell 3: live demo with sliders; the bottom line shows `bit-exact N/N`
- Cell 5: FPGA frames/s vs Python on the ARM

## Troubleshooting

| Problem | What to do |
|---|---|
| Build stops with an error | Copy the red lines from the Tcl Console and send them |
| `scp` not found | Windows Settings, Optional features, add **OpenSSH Client**; or upload the files with JupyterLab's Upload button |
| `ID register reads ...` error | Old `homera.hwh` or `homera.bit` on the board; copy both again |
| A cell hangs at the DMA | Kernel, Restart, then run all cells again; tell me the cell number |
