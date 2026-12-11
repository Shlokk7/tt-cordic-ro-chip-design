/*
 * ring_osc.v - A ring oscillator: a loop of inverting gates that oscillates
 *              on its own. Its speed shows how fast this chip's transistors
 *              really are.
 *
 * Copyright (c) 2026 Shlok Nagori
 * SPDX-License-Identifier: Apache-2.0
 *
 * HOW IT WORKS
 *   Connect an odd number of inverting gates in a circle. A 1 going in comes
 *   out as a 0, which goes round and comes back as a 1, and so on forever.
 *   One trip round the loop flips the signal, so one full oscillation is two
 *   trips:
 *
 *       period = 2 x STAGES x (delay of one gate)
 *
 *   The first gate is a NAND instead of an inverter. When `enable` is 1 it
 *   behaves exactly like an inverter. When `enable` is 0 its output is stuck
 *   at 1, so the ring stops and uses no power.
 *
 *       enable --+
 *                NAND --> INV --> INV --> ... --> INV --+
 *            +---                                       |
 *            +------------------------------------------+
 *                 ^
 *                 osc_out is taken from the NAND output
 *
 * TWO VERSIONS OF THIS MODULE (picked with `ifdef)
 *   - Real hardware (default): the chip process's own standard cells,
 *     placed by name (see ring_cells.v). We place them by name because the
 *     synthesis tool would otherwise see a loop of gates as a mistake and
 *     "optimise" it away.
 *   - Simulation model (when RING_OSC_BEHAVIORAL is defined, see
 *     test/Makefile): a gate loop with no delays would hang a simulator, so
 *     instead we toggle a signal after a pretend delay of 50 ps per gate.
 *
 * STAGES must be odd, or the ring will not oscillate.
 */

`default_nettype none

module ring_osc #(
    parameter integer STAGES = 31
) (
    input  wire enable,   // 1 = oscillate, 0 = stop (osc_out held at 1)
    output wire osc_out
);

`ifdef RING_OSC_BEHAVIORAL

  // ------------------------- simulation model ------------------------------
  localparam real STAGE_DELAY_NS = 0.05;  // pretend each gate takes 50 ps

  reg osc = 1'b1;

  /* verilator lint_off BLKSEQ */  // simulation-only code, '=' is intended
  always begin
    if (enable === 1'b1) begin
      #(STAGE_DELAY_NS * STAGES) osc = ~osc;  // half a period, then flip
    end else begin
      osc = 1'b1;  // stopped: NAND output sits at 1
      @(enable);   // wait until enable changes
    end
  end
  /* verilator lint_on BLKSEQ */

  assign osc_out = osc;

`else

  // ------------------------- real hardware ---------------------------------
  // ring_nand and ring_inv are thin wrappers around this chip process's own
  // NAND and inverter cells. They live in ring_cells.v, the only file that
  // differs between the sky130, GF180 and IHP versions of this project.
  //
  // node[0] is the NAND output, node[i] is the output of inverter i.
  /* verilator lint_off UNOPTFLAT */
  (* keep *) wire [STAGES-1:0] node;
  /* verilator lint_on UNOPTFLAT */

  (* keep *) ring_nand u_nand (
      .a(enable),
      .b(node[STAGES-1]),  // feedback from the end of the chain
      .y(node[0])
  );

  genvar i;
  generate
    for (i = 1; i < STAGES; i = i + 1) begin : g_inverter
      (* keep *) ring_inv u_inv (
          .a(node[i-1]),
          .y(node[i])
      );
    end
  endgenerate

  assign osc_out = node[0];

`endif

endmodule
