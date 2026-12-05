# HOMERA results (simulation stage, 3 Dec 2026)

## Verification status (all confirmed in Vivado 2024.1 xsim on 3 Dec 2026)
| Test | Result |
|---|---|
| `tb_homera_neuron`: 11 hand cases + 20,000 random | ALL PASSED |
| `tb_homera_ctrl`: 13 hand cases | ALL PASSED |
| `tb_homera_32`: 90 frames, 15,117 spikes, random stream gaps | PASS, bit-exact vs Python |
| `tb_homera_128`: 40 frames, 64,666 spikes | PASS, bit-exact vs Python |
| Mutation check (wrong OFF leak injected) | caught at line 4 |
| Synthesis + implementation | 0 errors, 0 critical warnings |

## Hardware results (Vivado 2024.1, xc7a35tftg256-1, 128×128, 50 MHz constraint, implemented)
Reports: `reports/utilization_128.rpt`, `timing_128.rpt`, `power_128.rpt`.

| Resource | Used | Available | % |
|---|---|---|---|
| Slice LUTs | 418 (incl. 16 as LUT-RAM) | 20,800 | 2.0 |
| Slice registers | 277 | 41,600 | 0.7 |
| Block RAM tiles (36 Kb) | 19.5 | 50 | 39 |
| DSP slices | 0 | 90 | 0 |

- **Timing:** met at 50 MHz, worst slack +3.92 ns, so the critical path is about 16.1 ns (about 62 MHz).
  The slowest path is the per-pixel read-modify-write (state RAM → neuron → state RAM).
  Registering the RAM output would raise this further.
- **Throughput:** 1 pixel per clock. At 50 MHz that is about 3,050 frames/s at 128×128, and 200 fps uses about 7 % of it.
- **Power (vectorless estimate):** 0.124 W total = 0.071 W static + 0.053 W dynamic, of which block RAM is 0.040 W.
  Pins were unconstrained and toggle rates default, so treat this as an estimate. A simulation-based (SAIF) estimate is better for the paper.
- **Comparison with the base paper** (Phillip et al., 2025, XC7A75T, 128×128): 3,720 LUTs, 3,711 FFs, 98.5 BRAM.
  HOMERA uses about 9× fewer LUTs and 5× fewer BRAMs on a smaller FPGA. **Caveat:** their model is richer (contrast gain control,
  Gaussian filters), so say "a simpler retina with on-chip homeostasis", not "a better retina".
- First implementation (counter and controller in the same cycle as the neuron) had only +0.27 ns slack.
  An extra pipeline stage (S3) fixed it without changing behaviour; both golden tests pass bit-exactly before and after.

## Experiment 3: classifier accuracy under changed conditions (main result)
MNIST digits on a 32×32 retina, 6 jittered frames per digit (like N-MNIST).
A logistic-regression readout on spike counts is trained on **normal** lighting only.
12,000 training and 6,000 test digits, 3 seeds, mean ± std. `results/exp_mnist.json`, `fig_mnist_accuracy.png`.

| Design | Normal | Dim (30 %) | Low contrast | Noisy (σ=20) | Dim + noisy |
|---|---|---|---|---|---|
| Fixed th=25 (best on normal) | 88.4 ± 0.2 | 11.5 ± 0.0 | 12.6 ± 0.2 | 12.3 ± 1.4 | 11.8 ± 0.2 |
| Fixed th=10 (best fixed for dim) | 83.7 ± 0.2 | 43.5 ± 2.5 | 53.7 ± 1.8 | 10.0 ± 0.3 | 11.3 ± 1.9 |
| Fixed th=40 | 87.4 ± 0.2 | 11.4 ± 0.0 | 11.4 ± 0.0 | 15.0 ± 0.8 | 39.2 ± 0.2 |
| Adaptive, shared, symmetric leak | 87.3 ± 0.1 | 53.5 ± 1.6 | 63.9 ± 0.7 | 30.3 ± 2.5 | 15.9 ± 1.7 |
| Adaptive, shared, asymmetric leak | 87.4 ± 0.2 | 62.6 ± 1.2 | 71.0 ± 0.7 | 37.7 ± 0.7 | 21.0 ± 0.6 |
| Adaptive, split, symmetric leak | 87.5 ± 0.2 | 56.7 ± 0.2 | 66.2 ± 0.3 | 31.8 ± 1.1 | 16.8 ± 0.9 |
| **HOMERA (split, asymmetric)** | 87.4 ± 0.2 | **64.0 ± 0.9** | **72.2 ± 0.5** | **41.0 ± 0.6** | 24.7 ± 1.0 |

Takeaways:
- No single fixed threshold works everywhere. Each one fails under at least three conditions.
- HOMERA costs about 1 point under normal lighting and gains 29–60 points elsewhere.
- Asymmetric leak gives +7 to +9 points; split thresholds +1.4 to +3.7 points; both together are best.
- Weak spot: dim + noisy (24.7 %). Fixed th=40 happens to fit that one case better (39.2 %).

## Experiments 1 and 2: 128×128 cat video
Jittered cat photo, 30-frame phases. Spikes are scored against the same retina's response to the noise-free, normally lit video
(within 1 pixel). The first 10 frames of each phase are not scored. `results/exp_video.json`, `fig_rate_regulation.png`, `fig_spike_images.png`.

| | Fixed th=20 (best F1 on normal) | | HOMERA | |
|---|---|---|---|---|
| Condition | spikes/frame | F1 | spikes/frame | F1 |
| Normal | 1,235 | 67.6 | 1,110 | 67.3 |
| Dim | 112 | 16.2 | 880 | **33.6** |
| Low contrast | 143 | 22.0 | 625 | **35.2** |
| Noisy | 7,730 | 29.7 | 1,322 | 28.6 |
| Dim + noisy | 4,432 | 28.7 | 1,274 | 24.7 |

Takeaways:
- In dim and low-contrast scenes, HOMERA roughly doubles F1.
- In noise, it gives the same F1 with about 6× fewer spikes: less bandwidth and less downstream work.
- It does **not** remove noise. Precision stays about 20 % under heavy noise at any threshold.
- Limitation: after a noisy phase the threshold comes down slowly (−6 % per frame), so a following low-contrast scene takes about 12 frames to recover.

## Experiment 5: fractional bits of the low-pass state
HOMERA on MNIST-jitter, 1 seed, 8,000 / 4,000 digits. `results/exp_bits.json`.
Accuracy is flat from F = 1 to F = 6 (normal 86.5–86.7, dim 64.5–66.0, noisy 43.7–45.3).
F = 0 loses about 3 points under dim + noisy. So F = 1 is enough, which would save 3 bits per pixel. The RTL currently uses F = 4.

## Honest limitations (put these in the paper)
- Synthetic lighting changes (gain, contrast, Gaussian noise) on still images with jitter; no real sensor data yet.
- A linear readout, not a trained SNN; the claim is about robustness, not state-of-the-art accuracy.
- The retina is simpler than the base paper's (no contrast gain control stage, linear photoreceptor).
- Target band R_MIN/R_MAX is set once per resolution; it is not learned.
- Single-frame-rate controller; recovery speed vs ringing is a trade-off that needs tuning.

## Board stage (3 Dec 2026)
| Item | Result |
|---|---|
| Board design synthesis / implementation / bitstream (Vivado 2024.1) | 0 errors, 0 DRC violations, timing met at 50 MHz (+4.90 ns) |
| Board resources | 1,097 LUTs (5 %), 862 FFs, 27.5 BRAM (55 %), 0 DSP; power estimate 0.110 W |
| Pins | all match the EDGE Artix-7 pin file (clk N11, UART C4/D4, VGA, SW, LED, 7-seg, buttons) |
| Board-level simulation (Icarus): ping, reset, 3 frames over 2 Mbaud UART | PASS, bit-exact against the golden model |
| VGA output captured from simulation | correct layout (input, spikes, bars, mode square) |
| Live app vs simulated board | golden test 40/40, live 460/460 frames bit-exact |
| Real board | not yet run |
