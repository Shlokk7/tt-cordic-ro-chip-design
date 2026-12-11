/*
 * cordic.v - Calculates sine and cosine of an angle using the CORDIC method.
 *
 * Copyright (c) 2026 Shlok Nagori
 * SPDX-License-Identifier: Apache-2.0
 *
 * ---------------------------------------------------------------------------
 * HOW TO USE
 *   1. Put an angle on `angle` and pulse `start` high for one clock cycle.
 *   2. Ten clock cycles later `done` goes high.
 *   3. Read `cos_out` and `sin_out`. They stay valid until the next start.
 *
 * NUMBER FORMATS
 *   angle   : 0..255 covers one full turn, so 1 step = 360/256 = 1.40625 deg.
 *             e.g. 0 = 0 deg, 64 = 90 deg, 128 = 180 deg, 192 = 270 deg.
 *   cos/sin : signed 8-bit, -127..+127 means -1.0..+1.0.
 *             e.g. sin(90 deg) = +127, cos(180 deg) = -127.
 *   Accuracy: every result is within 1 step of round(127 * sin/cos(angle)).
 *
 * HOW IT WORKS (the short version)
 *   Start with an arrow lying along the x-axis. Rotate it toward the target
 *   angle in 10 steps that get smaller each time. Step i turns the arrow by
 *   atan(1/2^i) degrees, either forwards or backwards, whichever moves it
 *   closer to the target. Turning by that particular angle needs only a
 *   shift right by i bits and an add, so there are no multipliers.
 *   At the end the arrow tip is at (cos, sin) of the target angle.
 *
 *   Each step also stretches the arrow by a little. Over all 10 steps it
 *   grows by K = 1.6468, so we start with a shorter arrow (1/K long) and it
 *   finishes at exactly the length we want.
 *
 *   CORDIC only works for angles between -99 and +99 degrees. For angles
 *   in the left half of the circle (90..270 deg) we instead rotate by
 *   (angle - 180 deg), starting from an arrow pointing the opposite way
 *   (along -x). Rotating the flipped arrow gives the same answer.
 * ---------------------------------------------------------------------------
 */

`default_nettype none

module cordic (
    input  wire              clk,
    input  wire              rst_n,     // active-low synchronous reset
    input  wire              start,     // 1-cycle pulse: begin a calculation
    input  wire        [7:0] angle,     // sampled when start is high
    output wire signed [7:0] cos_out,
    output wire signed [7:0] sin_out,
    output reg               done       // high when cos_out/sin_out are valid
);

  // -------------------------------------------------------------------------
  // Sizes. These were picked with a Python model (see test/test.py) as the
  // smallest choice that keeps every result within 1 step of the true value.
  //   x, y : 12-bit signed. The 8-bit answer plus 3 extra fraction bits
  //          (to soak up rounding errors) plus 1 bit of headroom.
  //   z    : 12-bit signed angle. A full turn is 4096 here (256 * 16), so it
  //          has 4 more bits of detail than the 8-bit input angle.
  // -------------------------------------------------------------------------
  localparam integer FRAC_BITS = 3;  // extra fraction bits in x and y

  // Starting arrow length = 127 * 2^3 / K = 1016 / 1.6468 = 617
  localparam signed [11:0] X_START = 12'sd617;

  localparam [3:0] LAST_STEP = 4'd9;  // steps are numbered 0..9

  reg signed [11:0] x;     // arrow x coordinate -> becomes cos
  reg signed [11:0] y;     // arrow y coordinate -> becomes sin
  reg signed [11:0] z;     // angle still left to rotate
  reg        [ 3:0] step;  // which of the 10 steps we are on
  reg               busy;  // high while the 10 steps are running

  // -------------------------------------------------------------------------
  // Angle table: how far step i rotates, = atan(1/2^i), in units where a
  // full turn is 4096. The comments show the exact angle in degrees;
  // the stored numbers are those angles rounded to the nearest unit.
  // -------------------------------------------------------------------------
  reg signed [11:0] step_angle;

  always @(*) begin
    case (step)
      4'd0:    step_angle = 12'sd512;  // 45.000 deg
      4'd1:    step_angle = 12'sd302;  // 26.565 deg
      4'd2:    step_angle = 12'sd160;  // 14.036 deg
      4'd3:    step_angle = 12'sd81;   //  7.125 deg
      4'd4:    step_angle = 12'sd41;   //  3.576 deg
      4'd5:    step_angle = 12'sd20;   //  1.790 deg
      4'd6:    step_angle = 12'sd10;   //  0.895 deg
      4'd7:    step_angle = 12'sd5;    //  0.448 deg
      4'd8:    step_angle = 12'sd3;    //  0.224 deg
      4'd9:    step_angle = 12'sd1;    //  0.112 deg
      default: step_angle = 12'sd0;
    endcase
  end

  // -------------------------------------------------------------------------
  // Setting up the start position
  //
  // The top two bits of `angle` give the quadrant:
  //   00 = 0..90 deg     01 = 90..180 deg    10 = 180..270 deg   11 = 270..360
  // Quadrants 01 and 10 are the left half of the circle. For those we flip
  // the starting arrow to point along -x and rotate by (angle - 180 deg).
  //
  // Neat trick: in all four quadrants the angle we actually rotate by is
  // just the low 7 bits of `angle` read as a signed number (-64..63, which is
  // -90..+88.6 deg). Shift that left by 4 bits to get the 4096-per-turn units.
  // -------------------------------------------------------------------------
  wire flip_start = angle[7] ^ angle[6];  // 1 for the left half of the circle

  wire signed [11:0] z_start = {angle[6], angle[6:0], 4'b0000};

  // -------------------------------------------------------------------------
  // One rotation step
  //
  // If the angle left (z) is zero or positive, turn the arrow forwards
  // (anticlockwise); otherwise turn it backwards. `>>>` is an arithmetic
  // shift right, i.e. divide by 2^step while keeping the sign.
  // -------------------------------------------------------------------------
  wire turn_forwards = ~z[11];  // sign bit is 0 -> z >= 0

  wire signed [11:0] x_shifted = x >>> step;
  wire signed [11:0] y_shifted = y >>> step;

  always @(posedge clk) begin
    if (!rst_n) begin
      x    <= 12'sd0;
      y    <= 12'sd0;
      z    <= 12'sd0;
      step <= 4'd0;
      busy <= 1'b0;
      done <= 1'b0;
    end else if (start) begin
      // Load the starting arrow and the angle to rotate by.
      x    <= flip_start ? -X_START : X_START;
      y    <= 12'sd0;
      z    <= z_start;
      step <= 4'd0;
      busy <= 1'b1;
      done <= 1'b0;
    end else if (busy) begin
      if (turn_forwards) begin
        x <= x - y_shifted;
        y <= y + x_shifted;
        z <= z - step_angle;
      end else begin
        x <= x + y_shifted;
        y <= y - x_shifted;
        z <= z + step_angle;
      end

      if (step == LAST_STEP) begin
        busy <= 1'b0;
        done <= 1'b1;
      end
      step <= step + 4'd1;
    end
  end

  // -------------------------------------------------------------------------
  // Turning x and y into 8-bit answers
  //
  // x and y have 3 extra fraction bits. Add half a step (4 = 0.5 * 2^3) and
  // shift right 3 to round to the nearest whole value. Then clamp to
  // -127..+127, because rounding can very occasionally land on 128.
  // -------------------------------------------------------------------------
  function automatic signed [7:0] round_and_clamp(input signed [11:0] value);
    reg signed [11:0] rounded;
    begin
      rounded = (value + 12'sd4) >>> FRAC_BITS;
      if (rounded > 12'sd127)
        round_and_clamp = 8'sd127;
      else if (rounded < -12'sd127)
        round_and_clamp = -8'sd127;
      else
        round_and_clamp = rounded[7:0];
    end
  endfunction

  assign cos_out = round_and_clamp(x);
  assign sin_out = round_and_clamp(y);

endmodule
