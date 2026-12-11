/*
 * sync_rise.v - Safely brings an outside button/pin signal into the chip's
 *               clock domain and gives a 1-cycle pulse when it goes 0 -> 1.
 *
 * Copyright (c) 2026 Shlok Nagori
 * SPDX-License-Identifier: Apache-2.0
 *
 * Why this is needed: a signal from outside the chip can change at any
 * moment, including right as the clock ticks. A flip-flop that catches a
 * signal mid-change can go briefly "undecided" (metastable). Passing the
 * signal through two flip-flops in a row gives it a full clock cycle to
 * settle, so the rest of the design only ever sees a clean 0 or 1.
 *
 * The third flip-flop remembers last cycle's value, so we can spot the
 * moment the input changes from 0 to 1.
 *
 * Note: the pulse comes out 2 to 3 clock cycles after the pin rises.
 */

`default_nettype none

module sync_rise (
    input  wire clk,
    input  wire rst_n,     // active-low synchronous reset
    input  wire async_in,  // signal from a pin (any timing)
    output wire rise       // 1-cycle pulse when async_in goes 0 -> 1
);

  reg [2:0] history;  // [0], [1] = synchroniser, [2] = previous value

  always @(posedge clk) begin
    if (!rst_n)
      history <= 3'b000;
    else
      history <= {history[1:0], async_in};
  end

  // "Is 1 now, was 0 last cycle"
  assign rise = history[1] & ~history[2];

endmodule
