## How it works

This tile holds two independent parts.

### 1. CORDIC sine/cosine calculator

You give it an angle as one byte (0–255 covers 0–360°, so 1 step = 1.40625°). Ten clock cycles later it gives back the cosine and sine as signed bytes, where −127…+127 means −1.0…+1.0. Every result is within 1 step of `round(127 × sin/cos)`.

CORDIC uses no multipliers. It starts with an arrow along the x-axis and turns it towards the target angle in 10 shrinking steps. Step *i* turns by atan(2⁻ⁱ), which needs only a right shift by *i* bits and an add. When it finishes, the arrow's tip is at (cos θ, sin θ). The arrow's starting length is pre-shrunk by the CORDIC gain (K ≈ 1.6468) so the final length comes out right. Angles in the left half of the circle are handled by starting from an arrow pointing along −x and rotating by θ − 180°.

### 2. Ring oscillator speed meter

There are two ring oscillators: loops of 31 and 61 inverting gates. The chosen ring runs for a fixed number of clock cycles (the "window") while a 16-bit ripple counter counts its oscillations. From the count you can work out the ring's frequency and the delay of a single gate on this actual piece of silicon.

    ring frequency = count × f_clk / window
    gate delay     = (1/f_long − 1/f_short) / (2 × 30)

The second formula uses both rings, so the extra delay from the enable NAND, the wiring and the counter cancels out.

## How to test

**Pins**

| Pin | Direction | Name | Meaning |
|---|---|---|---|
| `ui_in[7:0]` | in | DATA | CORDIC: angle. Ring meter: `[0]` ring (0 = 31 gates, 1 = 61 gates), `[2:1]` window (0 = 64, 1 = 256, 2 = 1024, 3 = 4096 cycles) |
| `uio[0]` | in | CORDIC_START | rising edge starts a calculation |
| `uio[1]` | in | RO_START | rising edge starts a measurement |
| `uio[3:2]` | in | OUT_SEL | 0 = cos, 1 = sin, 2 = count low byte, 3 = count high byte |
| `uio[5]` | out | RO_OVERFLOW | count went past 65535: use a shorter window |
| `uio[6]` | out | CORDIC_DONE | sin/cos ready |
| `uio[7]` | out | RO_DONE | count ready |
| `uo_out[7:0]` | out | OUT | the byte chosen by OUT_SEL |

Hold a START pin high for at least 4 clock cycles, and keep `ui_in` steady while it is high.

**Sine and cosine**

1. Set `ui_in` to the angle, e.g. 32 for 45°.
2. Pulse CORDIC_START and wait for CORDIC_DONE.
3. Set OUT_SEL = 0 and read cos from `uo_out`, then OUT_SEL = 1 and read sin. Both are two's-complement, so 90 means +0.709 and 166 means −90 = −0.709.

**Gate speed**

1. Set `ui_in = 0b010` (short ring, 1024-cycle window).
2. Pulse RO_START and wait for RO_DONE.
3. Read the count low byte (OUT_SEL = 2) and high byte (OUT_SEL = 3). If RO_OVERFLOW is set, repeat with a shorter window.
4. Repeat with `ui_in = 0b011` (long ring).
5. Use the formulas above. Try different supply voltages to see how gate speed changes with voltage.

The design is tested at 50 MHz, but any clock up to 50 MHz works. A slower clock just means longer ring windows, so choose a shorter window to avoid overflow.

## External hardware

None. The Tiny Tapeout demo board can drive all the pins.
