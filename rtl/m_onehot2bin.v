/**
 * @file m_onehot2bin.v
 *
 * This module implements a one-hot to binary encoder. Given a WIDTH-bit
 * vector in which at most one bit is set, it drives out the binary index of
 * that bit. It is built as a mask-and-reduce: output bit k is the OR of every
 * input position whose index has bit k set, so the encode path costs nothing
 * but OR gates. clk and rst_n are present only to clock the simulation
 * assertion; the data path itself has no state and no latency.
 *
 * @param WIDTH The width of the input vector. It does not have to be a power
 *              of two. The output width follows from it as
 *              L2_WIDTH = $clog2(WIDTH), floored at 1 so that WIDTH = 1 still
 *              gives a legal port. It is declared as a localparam so a caller
 *              cannot override it and desync the two widths.
 *
 * @input clk   Clock for the assertion check only. Nothing else samples it.
 * @input rst_n Active-low reset. The assertion is suppressed while it is low,
 *              so illegal values seen during reset are ignored.
 * @input in    The vector to encode. At most one bit may be set.
 *
 * @output out  The binary index of the set bit in in, driven combinationally.
 *
 * An all-zero in is legal and expected: a caller idles by presenting zero. It
 * yields out = 0, indistinguishable from "bit 0 is set", so there is
 * deliberately no valid output here. A caller that idles already knows it is
 * idle and should carry that flag itself rather than pay for it in here.
 *
 * A multi-hot in is illegal and is caught: the assertion fires on the first
 * clock edge, after reset is released, on which more than one bit of in is
 * set. Left uncaught, out would silently be the bitwise OR of the set
 * indices.
 *
 * WIDTH = 1 is degenerate but handled correctly: the loops collapse to a
 * single iteration and out is a constant 0 on a 1-bit port, which is the
 * right index for the only legal input.
 */
module m_onehot2bin #(
    parameter WIDTH = 32,                                   // width of input vector
    localparam L2_WIDTH = (WIDTH == 1) ? 1 : $clog2(WIDTH)  // width of output vector
) (
    input                       clk,
    input                       rst_n,
    input   [WIDTH-1:0]         in,
    output  [L2_WIDTH-1:0]      out
);

////////////////////////////////////////////////////////////
// wire
////////////////////////////////////////////////////////////

wire    one_hot_assert_expr;

////////////////////////////////////////////////////////////
// encode
////////////////////////////////////////////////////////////

generate
    for (genvar k = 0; k < L2_WIDTH; k = k + 1) begin : g_bit
        wire [WIDTH-1:0] mask;
        for (genvar i = 0; i < WIDTH; i = i + 1) begin : g_mask
            assign mask[i] = (i >> k) & 1;  // bit k of index i
        end
        assign out[k] = |(mask & in);  // only the hot bit survives -> bit k of its index
    end
endgenerate

////////////////////////////////////////////////////////////
// multi-hot assert
////////////////////////////////////////////////////////////

assign one_hot_assert_expr = |(in & (in-1));

m_assert #(
    .MESSAGE("in is multi-hot")
) one_hot_assert (
    .clk(clk),
    .rst_n(rst_n),
    .expr(one_hot_assert_expr)
);

endmodule