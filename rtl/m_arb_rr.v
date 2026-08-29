/**
 * @file m_arb_rr.v
 *
 * Round-robin arbiter over N_AGENT valid/ready request channels, muxing the
 * winner onto a single valid/ready grant channel. Every cycle it asks which of
 * the agents asking right now is next in line: priority runs from a rotating
 * pointer upward, wrapping, and the first eligible agent wins. The pointer
 * moves to one past the agent served on every accepted beat, which is the whole
 * of the fairness mechanism. A lock pins the grant to one agent so a multi-beat
 * transaction cannot be interleaved with anyone else's traffic; it works by
 * masking every other agent out of the eligible set before arbitration, so a
 * locked arbiter is simply an arbiter with one candidate.
 *
 * @param  N_AGENT   Number of request channels. Sets the width of every req_*
 *                   port. N_AGENT = 1 is legal and degenerates to a
 *                   mask-gated pass-through.
 * @param  DATA_WDT  Width of one agent's payload slice. DATA_WDT = 1 leaves the
 *                   payload path vestigial and the module a pure arbiter.
 * @param  LA        Derived, not overridable: width of grant_id, $clog2 of
 *                   N_AGENT floored at 1 so N_AGENT = 1 still gives a legal port.
 *
 * @input  clk           All sampling is on the rising edge.
 * @input  rst_n         Active-low reset, asynchronously asserted and
 *                       synchronously released. Returns the pointer to agent 0,
 *                       clears the lock, and does nothing else.
 * @input  req_vld       Bit i = agent i is offering a beat. May be lowered before
 *                       the beat is accepted; req_rdy[i] is the commit point.
 * @input  req_mask      Bit i = agent i is excluded from arbitration this cycle,
 *                       active high. Applied combinationally before arbitration,
 *                       in the cycle it is presented.
 * @input  req_data      Per-agent payload, combinational. Only the winner's
 *                       slice reaches grant_data, and it does so in every cycle
 *                       the offer stands, not only on the accept.
 * @input  grant_rdy     The consumer can take the winner's beat this cycle.
 * @input  grant_lock    Pulse. Captures the agent winning this cycle and locks
 *                       the arbiter onto it from the next cycle. Discarded if
 *                       nobody is eligible that cycle; ignored while already
 *                       locked.
 * @input  grant_unlock  Pulse. Releases the lock from the next cycle. Takes
 *                       priority over a simultaneous grant_lock in either state.
 *
 * @output req_rdy       Bit i = agent i's beat is being taken this cycle. One-hot
 *                       when a beat transfers, all zero otherwise — never
 *                       don't-care.
 * @output grant_vld     A winner exists this cycle and is being offered. Low when
 *                       nobody is eligible, and low while the locked agent is not
 *                       asking or is masked.
 * @output grant_data    The offered beat's payload slice, req_data[grant_id].
 *                       Valid whenever grant_vld is high; don't-care otherwise.
 * @output grant_id      The offered beat's agent index. Valid whenever grant_vld
 *                       is high; don't-care otherwise.
 *
 * grant_vld is a revocable per-cycle offer, not a held one: it is recomputed
 * every cycle, so a standing unaccepted offer may move or vanish when the mask
 * withdraws the winner or a higher-priority requester arrives. grant_id and
 * grant_data track that offer cycle by cycle, so they are readable on a stalled
 * beat but may change under a consumer that has not yet raised grant_rdy.
 * Neither depends on grant_rdy, so a consumer may derive grant_rdy from them
 * without closing a combinational loop.
 *
 * Reset does not gate the outputs. While rst_n is low the arbiter keeps
 * arbitrating and a beat transfers if grant_rdy is high; only the pointer and
 * the lock are held at their reset values. Keeping traffic out during reset is
 * the integrator's job.
 *
 * Requires -g2012 for the packed 2-D req_data port and the localparam in the
 * parameter port list. The full contract, including the properties a testbench
 * should assert, is in spec/m_arb_rr_spec.html.
 */
module m_arb_rr #(
    parameter N_AGENT  = 8,                // Number of agents requesting arbitration
    parameter DATA_WDT = 1,                // Data width
    localparam LA = (N_AGENT == 1) ? 1 : $clog2(N_AGENT)
)(
    input                               clk,
    input                               rst_n,

    input  [N_AGENT-1:0]                req_vld,
    output [N_AGENT-1:0]                req_rdy,
    input  [N_AGENT-1:0]                req_mask,
    input  [N_AGENT-1:0][DATA_WDT-1:0]  req_data,

    output                              grant_vld,
    input                               grant_rdy,
    output [DATA_WDT-1:0]               grant_data,
    input                               grant_lock,
    input                               grant_unlock,
    output [LA-1:0]                     grant_id
);

/////////////////////////////////////////////////////////
// wire
/////////////////////////////////////////////////////////

wire                    lock_set;
wire                    lock_clr;
wire                    locked;

wire    [N_AGENT-1:0]   req_mask_lock;
wire    [N_AGENT-1:0]   req_elig;
wire    [N_AGENT-1:0]   req_elig_from_ptr;
wire    [N_AGENT*2-1:0] req_elig_ordered;
wire    [N_AGENT*2-1:0] first_set_out;

wire    [N_AGENT-1:0]   winner_from_ptr;
wire    [N_AGENT-1:0]   winner_wrapped;
wire    [N_AGENT-1:0]   winner;

wire                    rr_ptr_en;
wire    [N_AGENT-1:0]   rr_ptr_in;
wire    [N_AGENT-1:0]   rr_ptr;

wire                    locked_agent_en;
wire    [N_AGENT-1:0]   locked_agent;

/////////////////////////////////////////////////////////
// req_elig
/////////////////////////////////////////////////////////

assign req_mask_lock     = req_mask | ({N_AGENT{locked}} & ~locked_agent);   // a lock masks out everybody else before arbitration, so nothing downstream needs to know about it
assign req_elig          = req_vld & ~req_mask_lock;
assign req_elig_from_ptr = ~(rr_ptr-1) & req_elig;

/////////////////////////////////////////////////////////
// first set
/////////////////////////////////////////////////////////

assign req_elig_ordered = {req_elig, req_elig_from_ptr};

m_first_set #(
    .WIDTH(N_AGENT*2),
    .MSB_FIRST(0)
) winner_scan (
    .in(req_elig_ordered),
    .first_set(first_set_out)
);

assign winner_from_ptr = first_set_out[N_AGENT-1:0];
assign winner_wrapped  = first_set_out[N_AGENT*2-1:N_AGENT];

/////////////////////////////////////////////////////////
// locked agent
/////////////////////////////////////////////////////////

assign locked_agent_en = lock_set;
assign winner = winner_from_ptr | winner_wrapped;   // at most one of them is ever nonzero, so OR folds them

m_ff #(
    .WIDTH(N_AGENT),
    .RST_N_EN(1),
    .RESET_VAL({N_AGENT{1'b0}})
) locked_agent_ff (
    .clk(clk),
    .rst_n(rst_n),
    .enable(locked_agent_en),
    .data_in(winner),
    .data_out(locked_agent)
);

/////////////////////////////////////////////////////////
// req_rdy
/////////////////////////////////////////////////////////

assign req_rdy = winner & {N_AGENT{grant_rdy}};   // the winner, only once the consumer takes it — locked or not

/////////////////////////////////////////////////////////
// grant_vld
/////////////////////////////////////////////////////////

assign grant_vld = |req_elig;

/////////////////////////////////////////////////////////
// grant_data
/////////////////////////////////////////////////////////

m_mux_one_hot #(
    .WIDTH(DATA_WDT),
    .DEPTH(N_AGENT)
) mux_one_hot_grant_data(
    .clk(clk),
    .rst_n(rst_n),
    .in(req_data),
    .sel(winner),
    .out(grant_data)
);

/////////////////////////////////////////////////////////
// grant_id
/////////////////////////////////////////////////////////

m_onehot2bin #(
    .WIDTH(N_AGENT)
) grant_id_enc (
    .clk(clk),
    .rst_n(rst_n),
    .in(winner),
    .out(grant_id)
);

/////////////////////////////////////////////////////////
// rr_ptr
/////////////////////////////////////////////////////////

assign rr_ptr_en = grant_vld & grant_rdy;
assign rr_ptr_in = (req_rdy << 1) | (req_rdy >> (N_AGENT-1));

m_ff #(
    .WIDTH(N_AGENT),
    .RST_N_EN(1),
    .RESET_VAL({{N_AGENT-1{1'b0}}, 1'b1})   // one-hot on agent 0: the pointer is one-hot in every state, reset included
) rr_ptr_ff (
    .clk(clk),
    .rst_n(rst_n),
    .enable(rr_ptr_en),
    .data_in(rr_ptr_in),
    .data_out(rr_ptr)
);

/////////////////////////////////////////////////////////
// lock/unlock
/////////////////////////////////////////////////////////

assign lock_set = grant_lock & grant_vld & ~locked;   // ~locked is a guard, not a requirement: with the lock folded into the mask a mid-lock re-capture would rewrite the same agent
assign lock_clr = grant_unlock;

m_sr_ff #(
    .RST_N_EN(1),
    .RESET_VAL(1'b0),
    .SET_DOMINANT(0)
) lock_sr_ff (
    .clk(clk),
    .rst_n(rst_n),
    .set(lock_set),
    .reset(lock_clr),
    .out(locked)
);

endmodule