/*
 * ro_meter.v - Measures the frequency of two on-chip ring oscillators.
 *
 * Copyright (c) 2026 Shlok Nagori
 * SPDX-License-Identifier: Apache-2.0
 *
 * ---------------------------------------------------------------------------
 * HOW TO USE
 *   1. Choose a ring with `ring_sel` and a measuring window with
 *      `window_sel`, then pulse `start` for one clock cycle.
 *   2. The chosen ring runs for exactly WINDOW clock cycles while a counter
 *      counts its oscillations.
 *   3. When `done` goes high, read `count` (and check `overflow`).
 *
 *   ring_sel   : 0 = short ring (31 gates), 1 = long ring (61 gates)
 *   window_sel : 0 = 64, 1 = 256, 2 = 1024, 3 = 4096 clock cycles
 *
 *   Ring frequency  = count x f_clk / WINDOW
 *   Gate delay      = 1 / (2 x STAGES x ring frequency)
 *
 *   Better: measure BOTH rings with the same window and use
 *       gate delay = (1/f_long - 1/f_short) / (2 x 30)
 *   The extra NAND, wiring and counter input affect both rings equally,
 *   so they cancel out and only the 30 extra inverters are left.
 *
 * WHY THE COUNTER IS A "RIPPLE" COUNTER
 *   The ring can run at hundreds of MHz, much faster than the normal clock.
 *   A normal counter would have to finish a full 16-bit add in one ring
 *   period, which may be too slow. In a ripple counter, each flip-flop just
 *   toggles when the bit below it falls from 1 to 0 (exactly like the digits
 *   of a car odometer rolling over), so only the first flip-flop has to run
 *   at the full ring speed.
 *
 *   The catch: while counting, the bits do not all change at the same time,
 *   so `count` is only safe to read after the ring has stopped. That is why
 *   we wait for `done`.
 * ---------------------------------------------------------------------------
 */

`default_nettype none

module ro_meter (
    input  wire        clk,
    input  wire        rst_n,       // active-low synchronous reset
    input  wire        start,       // 1-cycle pulse: begin a measurement
    input  wire        ring_sel,    // sampled when start is high
    input  wire [1:0]  window_sel,  // sampled when start is high
    output wire [15:0] count,       // oscillations counted in the window
    output reg         overflow,    // 1 = count went past 65535 (too big)
    output reg         done         // 1 = measurement finished, count valid
);

  localparam integer SHORT_STAGES = 31;
  localparam integer LONG_STAGES  = 61;

  // -------------------------------------------------------------------------
  // Control state machine (runs on the normal clock)
  //
  //   IDLE   --start-->  CLEAR  -->  RUN (window cycles)  -->  SETTLE --> IDLE
  //
  //   CLEAR  : zero the counter (rings are off)
  //   RUN    : selected ring is on, counter counts
  //   SETTLE : ring is off; give the ripple counter one cycle to settle
  // -------------------------------------------------------------------------
  localparam [1:0] S_IDLE   = 2'd0;
  localparam [1:0] S_CLEAR  = 2'd1;
  localparam [1:0] S_RUN    = 2'd2;
  localparam [1:0] S_SETTLE = 2'd3;

  reg [1:0]  state;
  reg        use_long_ring;    // saved copy of ring_sel
  reg [1:0]  saved_window;     // saved copy of window_sel
  reg [11:0] cycles;           // clock cycles spent in RUN so far
  reg        clear_counter;    // 1 = hold the ripple counter at zero
  reg        enable_short;     // ring enables come straight from flip-flops
  reg        enable_long;      // so they never glitch

  // The last value of `cycles` before the window ends (window length - 1)
  reg [11:0] last_cycle;

  always @(*) begin
    case (saved_window)
      2'd0:    last_cycle = 12'd63;
      2'd1:    last_cycle = 12'd255;
      2'd2:    last_cycle = 12'd1023;
      default: last_cycle = 12'd4095;
    endcase
  end

  always @(posedge clk) begin
    if (!rst_n) begin
      state         <= S_IDLE;
      use_long_ring <= 1'b0;
      saved_window  <= 2'd0;
      cycles        <= 12'd0;
      clear_counter <= 1'b1;
      enable_short  <= 1'b0;
      enable_long   <= 1'b0;
      done          <= 1'b0;
    end else begin
      case (state)
        S_IDLE: begin
          if (start) begin
            use_long_ring <= ring_sel;
            saved_window  <= window_sel;
            clear_counter <= 1'b1;
            done          <= 1'b0;
            state         <= S_CLEAR;
          end
        end

        S_CLEAR: begin
          // Release the counter and switch the chosen ring on.
          clear_counter <= 1'b0;
          cycles        <= 12'd0;
          enable_short  <= ~use_long_ring;
          enable_long   <= use_long_ring;
          state         <= S_RUN;
        end

        S_RUN: begin
          // The ring was switched on at the start of this state. Switching it
          // off when cycles == last_cycle keeps it on for exactly
          // (last_cycle + 1) = window length clock cycles.
          cycles <= cycles + 12'd1;
          if (cycles == last_cycle) begin
            enable_short <= 1'b0;
            enable_long  <= 1'b0;
            state        <= S_SETTLE;
          end
        end

        default: begin  // S_SETTLE
          done  <= 1'b1;
          state <= S_IDLE;
        end
      endcase
    end
  end

  // -------------------------------------------------------------------------
  // The two rings
  // -------------------------------------------------------------------------
  wire short_osc;
  wire long_osc;

  ring_osc #(.STAGES(SHORT_STAGES)) u_short_ring (.enable(enable_short), .osc_out(short_osc));
  ring_osc #(.STAGES(LONG_STAGES))  u_long_ring  (.enable(enable_long),  .osc_out(long_osc));

  // A stopped ring sits at 1, so AND-ing the two outputs passes through
  // whichever ring is running. This avoids a multiplexer in the clock path,
  // which could make glitches when switching.
  wire ring_clock = short_osc & long_osc;

  // -------------------------------------------------------------------------
  // 16-bit ripple counter
  //
  // Every stage is the same: a flip-flop that flips (0->1 or 1->0) whenever
  // its input signal falls from 1 to 0. Stage b's output is stage b+1's input.
  //
  //   tick[0]  = inverted ring clock, so it falls when the ring rises.
  //              Stage 0 therefore flips once per ring oscillation.
  //   tick[b+1] = output of stage b. It falls (1 -> 0) exactly when that
  //              bit "rolls over", which is when the next bit should flip.
  // -------------------------------------------------------------------------
  wire [16:0] tick;
  assign tick[0] = ~ring_clock;

  genvar b;
  generate
    for (b = 0; b < 16; b = b + 1) begin : g_ripple
      reg bit_q;

      always @(negedge tick[b] or posedge clear_counter) begin
        if (clear_counter)
          bit_q <= 1'b0;
        else
          bit_q <= ~bit_q;
      end

      assign tick[b+1] = bit_q;
    end
  endgenerate

  assign count = tick[16:1];

  // Overflow: set (and kept set) when the top bit falls, i.e. the counter
  // wrapped from 65535 back to 0.
  always @(negedge tick[16] or posedge clear_counter) begin
    if (clear_counter)
      overflow <= 1'b0;
    else
      overflow <= 1'b1;
  end

endmodule
