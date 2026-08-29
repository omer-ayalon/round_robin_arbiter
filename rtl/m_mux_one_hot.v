/**
 * @file m_mux_one_hot.v
 *
 * One-hot multiplexer. Given DEPTH words of WIDTH bits and a DEPTH-bit
 * select vector in which at most one bit is set, it drives out the selected
 * word. It is built as an AND-mask and an OR-fold: every word is masked by
 * its own select bit, so all but the selected word collapse to zero, and the
 * masked words are then OR-folded together. Zero is the identity for OR, so
 * the survivor passes through untouched. clk and rst_n are present only to
 * clock the simulation assertions; the data path itself has no state and no
 * latency.
 *
 * @param  WIDTH  Width of one input word and of the output, in bits.
 * @param  DEPTH  Number of input words, and the width of sel.
 *
 * @input  clk    Clock for the assertion checks only. Nothing else samples it.
 * @input  rst_n  Active-low reset. Both assertions are suppressed while it
 *                is low, so illegal values seen during reset are ignored.
 * @input  in     The candidate words, indexed by select bit position.
 * @input  sel    One-hot select. At most one bit may be set, and no bit may
 *                be x or z.
 *
 * @output out    The selected word, driven combinationally.
 *
 * An all-zero sel is legal and expected: a caller idles by presenting zero.
 * It yields out = 0, indistinguishable from selecting a word that happens to
 * be zero, so there is deliberately no valid output here. A caller that idles
 * already knows it is idle and should carry that flag itself.
 *
 * A multi-hot sel is illegal and is caught: the multi-hot assertion fires on
 * the first clock edge, after reset is released, on which more than one bit
 * of sel is set. Left uncaught, out would silently be the bitwise OR of every
 * selected word.
 *
 * An x or z anywhere in sel is likewise illegal and is caught, by a separate
 * assertion rather than by folding the test into the multi-hot expression. It
 * needs its own check because an unknown sel poisons that expression, and a
 * Verilog if on an unknown condition takes the false branch, so the multi-hot
 * assertion would fall silent exactly when something has gone wrong. The test
 * is ^sel === 1'bx: reduction XOR is unknown if any single bit is, and === is
 * required so the result is a hard 0 or 1 rather than another unknown.
 *
 * DEPTH = 1 is degenerate but handled correctly: the fold collapses to its
 * first term and out is in[0] gated by the single select bit.
 */
module m_mux_one_hot #(
    parameter WIDTH = 2,
    parameter DEPTH = 4
)(
    input                               clk,
    input                               rst_n,
    input   [DEPTH-1:0][WIDTH-1:0]      in,
    input   [DEPTH-1:0]                 sel,
    output  [WIDTH-1:0]                 out
);

/////////////////////////////////////////////////////////
// wire
/////////////////////////////////////////////////////////

wire    [DEPTH-1:0][WIDTH-1:0]      gen_and;
wire    [DEPTH-1:0][WIDTH-1:0]      or_chain;
wire                                multi_hot_expr;
wire                                sel_x_z_expr;

/////////////////////////////////////////////////////////
// mux
/////////////////////////////////////////////////////////

generate
    for (genvar i = 0; i<DEPTH; i=i+1) begin : g_mux
        assign gen_and[i] = in[i] & {WIDTH{sel[i]}};

        if (i==0) begin : g_first
            assign or_chain[i] = gen_and[i];
        end else begin : g_rest
            assign or_chain[i] = or_chain[i-1] | gen_and[i];
        end
    end
endgenerate

/////////////////////////////////////////////////////////
// out
/////////////////////////////////////////////////////////

assign out = or_chain[DEPTH-1];

/////////////////////////////////////////////////////////
// assert - multi hot
/////////////////////////////////////////////////////////

assign multi_hot_expr = |(sel & (sel-1));

m_assert #(
    .MESSAGE("multi hot in sel(select) line")
) assert_multi_hot (
    .clk(clk),
    .rst_n(rst_n),
    .expr(multi_hot_expr)
);

/////////////////////////////////////////////////////////
// assert - x/z on sel
/////////////////////////////////////////////////////////

assign sel_x_z_expr = (^sel === 1'bx);  // reduction XOR: unknown if ANY bit is

m_assert #(
    .MESSAGE("x/z on the sel(select) line")
) assert_sel_x_z (
    .clk(clk),
    .rst_n(rst_n),
    .expr(sel_x_z_expr)
);

endmodule
