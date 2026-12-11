/*
 * project.v - Tiny Tapeout top level: CORDIC sine/cosine calculator plus a
 *             ring-oscillator speed meter, sharing one tile.
 *
 * Copyright (c) 2026 Shlok Nagori
 * SPDX-License-Identifier: Apache-2.0
 *
 * ---------------------------------------------------------------------------
 * PINS
 *   ui_in[7:0]   Data in. CORDIC: the angle (0..255 = 0..360 deg).
 *                Ring meter: [0] = ring select, [2:1] = window select.
 *
 *   uio_in[0]    CORDIC_START   rising edge starts a sin/cos calculation
 *   uio_in[1]    RO_START       rising edge starts a ring measurement
 *   uio_in[3:2]  OUT_SEL        what to show on uo_out:
 *                                 0 = cos   (signed, -127..127)
 *                                 1 = sin   (signed, -127..127)
 *                                 2 = ring count, low byte
 *                                 3 = ring count, high byte
 *   uio_out[5]   RO_OVERFLOW    ring count went past 65535
 *   uio_out[6]   CORDIC_DONE    sin/cos results are ready
 *   uio_out[7]   RO_DONE        ring count is ready
 *
 *   uo_out[7:0]  Data out, chosen by OUT_SEL
 *
 * Keep ui_in steady while a START pin is high, and hold START high for at
 * least 4 clock cycles (it goes through a 2-flip-flop synchroniser).
 * The two parts are independent and can even run at the same time.
 * ---------------------------------------------------------------------------
 */

`default_nettype none

module tt_um_shlokk7_cordic_ro (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  // -------------------------------------------------------------------------
  // Start buttons: synchronise the pins and turn each rising edge into a
  // single-cycle pulse.
  // -------------------------------------------------------------------------
  wire cordic_start;
  wire ro_start;

  sync_rise u_cordic_start_sync (
      .clk     (clk),
      .rst_n   (rst_n),
      .async_in(uio_in[0]),
      .rise    (cordic_start)
  );

  sync_rise u_ro_start_sync (
      .clk     (clk),
      .rst_n   (rst_n),
      .async_in(uio_in[1]),
      .rise    (ro_start)
  );

  // -------------------------------------------------------------------------
  // Part 1: CORDIC sine/cosine calculator
  // -------------------------------------------------------------------------
  wire signed [7:0] cos_value;
  wire signed [7:0] sin_value;
  wire              cordic_done;

  cordic u_cordic (
      .clk    (clk),
      .rst_n  (rst_n),
      .start  (cordic_start),
      .angle  (ui_in),
      .cos_out(cos_value),
      .sin_out(sin_value),
      .done   (cordic_done)
  );

  // -------------------------------------------------------------------------
  // Part 2: ring oscillator meter
  // -------------------------------------------------------------------------
  wire [15:0] ro_count;
  wire        ro_overflow;
  wire        ro_done;

  ro_meter u_ro_meter (
      .clk       (clk),
      .rst_n     (rst_n),
      .start     (ro_start),
      .ring_sel  (ui_in[0]),
      .window_sel(ui_in[2:1]),
      .count     (ro_count),
      .overflow  (ro_overflow),
      .done      (ro_done)
  );

  // -------------------------------------------------------------------------
  // Outputs
  // -------------------------------------------------------------------------
  wire [1:0] out_sel = uio_in[3:2];
  reg  [7:0] out_byte;

  always @(*) begin
    case (out_sel)
      2'd0:    out_byte = cos_value;
      2'd1:    out_byte = sin_value;
      2'd2:    out_byte = ro_count[7:0];
      default: out_byte = ro_count[15:8];
    endcase
  end

  assign uo_out = out_byte;

  // uio[7:5] are outputs (status flags), uio[4:0] are inputs.
  assign uio_out = {ro_done, cordic_done, ro_overflow, 5'b00000};
  assign uio_oe  = 8'b1110_0000;

  // List all unused inputs to prevent warnings
  wire _unused = &{ena, uio_in[7:4], 1'b0};

endmodule
