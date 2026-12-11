/*
 * ring_cells.v - The two logic gates used to build the ring oscillators,
 *                taken directly from the chip process's cell library.
 *
 * Copyright (c) 2026 Shlok Nagori
 * SPDX-License-Identifier: Apache-2.0
 *
 * This version is for: GlobalFoundries GF180 (shuttles named "ttgf...").
 *
 * This is the ONLY file that changes between chip processes, because each
 * factory names its gates (and their pins) differently. If you move to a
 * different shuttle, swap in that process's NAND2 and inverter cells here.
 *
 * Not compiled into the RTL simulation (it uses a model instead, see
 * ring_osc.v), because the simulator does not have the real cells.
 */

`default_nettype none

`ifndef RING_OSC_BEHAVIORAL

module ring_nand (
    input  wire a,
    input  wire b,
    output wire y   // y = NOT (a AND b)
);
  (* keep *) gf180mcu_fd_sc_mcu7t5v0__nand2_1 u_cell (.A1(a), .A2(b), .ZN(y));
endmodule

module ring_inv (
    input  wire a,
    output wire y   // y = NOT a
);
  (* keep *) gf180mcu_fd_sc_mcu7t5v0__inv_1 u_cell (.I(a), .ZN(y));
endmodule

`endif
