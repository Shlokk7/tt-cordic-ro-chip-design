![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# CORDIC sin/cos + ring oscillator meter (Tiny Tapeout, 1 tile)

**This copy is set up for the GlobalFoundries GF180 process: shuttles whose names start with `ttgf`.**

Two small designs that share one Tiny Tapeout tile:

1. **CORDIC calculator**: angle in, sine and cosine out, using only shifts and adds.
2. **Ring oscillator meter**: measures how fast the gates on your actual chip switch.

Pinout and usage: [docs/info.md](docs/info.md).

## Files, in the order to read them

| File | What it is |
|---|---|
| `src/sync_rise.v` | Turns a start pin into a clean one-clock pulse. The smallest file; start here. |
| `src/cordic.v` | The sine/cosine calculator. |
| `src/ring_osc.v` | One ring oscillator, built from hand-placed gates. |
| `src/ring_cells.v` | The NAND and inverter cells of this chip process. The only file that differs between processes. |
| `src/ro_meter.v` | Runs a ring for a fixed time and counts its oscillations. |
| `src/project.v` | Top level. Connects everything to the Tiny Tapeout pins. |
| `test/test.py` | cocotb tests, including a bit-exact Python model of the CORDIC. |

## Running the tests on your computer

You need Icarus Verilog and Python 3.

```sh
sudo apt install iverilog      # or: brew install icarus-verilog
pip install -r test/requirements.txt
cd test
make
```

You should see `TESTS=6 PASS=6 FAIL=0`. To look at the waveforms, open `test/tb.fst` in GTKWave or Surfer.

What the tests check:

- All 256 angles match the Python model bit for bit. Each result is also within 1 step of the true sin/cos (worst case 0.945 steps).
- `done` timing, and that results stay valid until the next start.
- Both rings give the expected counts, and the gate delay worked out from them matches the 50 ps used by the simulation model.
- The overflow flag sets when the count passes 65535 and clears on the next measurement.

The gate-level test (run automatically after hardening) skips the two ring tests. The real gate models have no delays, so a running ring would hang the simulator.

## Size

Yosys synthesis with the GlobalFoundries GF180 cell library gives about 20,900 µm² of cell area. That is about **38% of the 340 × 160 µm tile**, comfortably below the flow's 60% placement density target. The GitHub "gds" action reports the real figure after place-and-route.

## Before you submit

- [ ] Rename the top module to include your GitHub username, e.g. `tt_um_<username>_cordic_ro`. Change it in `src/project.v`, `info.yaml` (`top_module`) and `test/tb.v`.
- [ ] Make sure you are submitting to a `ttgf...` shuttle. For a different process, use the matching version of this project; only `src/ring_cells.v` and the template files differ.
- [ ] Push to GitHub and check that the **gds**, **test** and **docs** actions all pass.
- [ ] In the gds action's cell usage report, check there are at least 90 `gf180mcu_fd_sc_mcu7t5v0__inv_1` and 2 `gf180mcu_fd_sc_mcu7t5v0__nand2_1` cells. That confirms the ring oscillators were kept and not optimised away.
- [ ] Optionally add your Discord name to `info.yaml`.

## Resources

- [Tiny Tapeout FAQ](https://tinytapeout.com/faq/)
- [Digital design lessons](https://tinytapeout.com/digital_design/)
- [Build your design locally](https://www.tinytapeout.com/guides/local-hardening/)
