/**
 * @file m_sr_ff.v
 *
 * This module implements a set/reset flip-flop built on top of m_ff. The
 * stored bit is driven to 1 by set and to 0 by reset, and holds its value
 * on any cycle where neither input is asserted. When set and reset are
 * asserted together the winner is selected at elaboration time by
 * SET_DOMINANT, so the tie-break is a property of the instance rather
 * than something the caller has to resolve on its own inputs.
 *
 * @param  RST_N_EN     Enables the active-low asynchronous reset in the
 *                      underlying m_ff. When 0 the flop has no reset port
 *                      behavior and only set/reset drive the stored bit.
 * @param  RESET_VAL    The value the flop takes while rst_n is low, i.e.
 *                      whether the instance comes out of reset already
 *                      set.
 * @param  SET_DOMINANT Selects which input wins when set and reset are
 *                      high on the same cycle: 1 gives set priority, 0
 *                      gives reset priority. It has no effect when only
 *                      one of the two is asserted.
 *
 * @input  clk          The clock signal; the stored bit updates on its
 *                      rising edge.
 * @input  rst_n        The active-low reset, asynchronously asserted and
 *                      synchronously released, forcing out to RESET_VAL.
 * @input  set          Drives the stored bit to 1 on the next rising edge.
 * @input  reset        Drives the stored bit to 0 on the next rising edge.
 *
 * @output out          The current value of the stored bit.
 *
 * The flop's enable is set | reset, so a cycle with neither asserted
 * leaves the value untouched and costs no write. This also means an x or
 * z on either input propagates into m_ff's enable assertion and is caught
 * there.
 *
 * SET_DOMINANT is used as a bit index, so an m_assert instance flags any
 * value other than 0 or 1 rather than letting the out-of-range select
 * drive the stored bit to x silently.
 */
module m_sr_ff #(
    parameter RST_N_EN = 1,
    parameter RESET_VAL = 0,
    parameter SET_DOMINANT = 0
)(
    input               clk,
    input               rst_n,

    input               set,
    input               reset,

    output              out
);

/////////////////////////////////////////////////////////
// wire
/////////////////////////////////////////////////////////

wire            sr_latch_enable;
wire            sr_latch_in;
wire    [1:0]   set_reset;

/////////////////////////////////////////////////////////
// sr latch
/////////////////////////////////////////////////////////

assign set_reset = {set, reset};
assign sr_latch_enable = set | reset;
assign sr_latch_in = set_reset[SET_DOMINANT] ? SET_DOMINANT : ~SET_DOMINANT;

m_ff #(
    .WIDTH(1),
    .RST_N_EN(RST_N_EN),
    .RESET_VAL(RESET_VAL)
) sr_latch (
    .clk(clk),
    .rst_n(rst_n),
    .enable(sr_latch_enable),
    .data_in(sr_latch_in),
    .data_out(out)
);

/////////////////////////////////////////////////////////
// parameter assertion checking
/////////////////////////////////////////////////////////

// SET_DOMINANT is used as a bit index into set_reset, so anything outside
// 0/1 selects out of range and drives sr_latch_in to x with no other clue
wire expr = (SET_DOMINANT != 0) & (SET_DOMINANT != 1);

m_assert #(.MESSAGE("m_sr_ff SET_DOMINANT must be 0 or 1")
) m_sr_ff_set_dominant_assert (
    .clk(clk),
    .rst_n(rst_n),
    .expr(expr)
);

endmodule
