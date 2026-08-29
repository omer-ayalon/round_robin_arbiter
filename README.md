# m_arb_rr — round-robin arbiter

A parameterized round-robin arbiter in Verilog. `N_AGENT` valid/ready request
channels come in, one valid/ready grant channel goes out. Every cycle the
arbiter asks which of the agents asking *right now* is next in line: priority
runs from a rotating pointer upward, wrapping, and the first eligible agent
wins. The pointer moves to one past the agent served on every accepted beat —
that is the whole of the fairness mechanism. A lock pins the grant to one agent
so a multi-beat transaction cannot be interleaved with anyone else's traffic; it
works by masking every other agent out of the eligible set before arbitration, so
a locked arbiter is simply an arbiter with one candidate.

Arbitration is purely combinational: a request seen this cycle can be granted
and accepted this cycle. The only state is the pointer and the lock.

---

## Layout

```
rtl/    m_arb_rr.v        the arbiter
        m_first_set.v     isolate the first set bit of a vector (one-hot out)
        m_mux_one_hot.v   one-hot mux, AND-mask + OR-fold
        m_onehot2bin.v    one-hot to binary index encoder
        m_ff.v            parameterized flip-flop (enable, async active-low reset)
        m_sr_ff.v         set/reset flop on top of m_ff, elaboration-time tie-break
        m_assert.v        simulation-only assertion helper ($display + $finish)
tb/     tb.v              testbench
sim/    run.bat           compile + run (iverilog + vvp)
```

`m_arb_rr` is pure structural — `assign` and instantiations only. All `always`
blocks live in the leaf primitives (`m_ff`, `m_assert`).

---

## Interface

```verilog
module m_arb_rr #(
    parameter  N_AGENT  = 8,
    parameter  DATA_WDT = 1,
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
```

### Parameters

| Name | Meaning |
| --- | --- |
| `N_AGENT` | Number of request channels; sets the width of every `req_*` port. `N_AGENT = 1` is legal and degenerates to a mask-gated pass-through. |
| `DATA_WDT` | Width of one agent's payload slice. `DATA_WDT = 1` leaves the payload path vestigial and the module a pure arbiter. |
| `LA` | Derived, not overridable: width of `grant_id`. `$clog2(N_AGENT)` floored at 1, so `N_AGENT = 1` still gives a legal port. |

### Ports

| Port | Meaning |
| --- | --- |
| `clk` | All sampling is on the rising edge. |
| `rst_n` | Active-low reset, asynchronously asserted and synchronously released. Returns the pointer to agent 0, clears the lock, and does nothing else — the arbitration path stays live while it is low. |
| `req_vld` | Bit *i* = agent *i* is offering a beat. May be lowered before the beat is accepted; `req_rdy[i]` is the commit point. |
| `req_rdy` | Bit *i* = agent *i*'s beat is being taken this cycle. One-hot when a beat transfers, all zero otherwise — never don't-care. |
| `req_mask` | Bit *i* = agent *i* is excluded from arbitration this cycle, active high. Applied combinationally before arbitration, in the cycle it is presented. |
| `req_data` | Per-agent payload, combinational. Only the winner's slice reaches `grant_data`, and it does so in every cycle the offer stands, not only on the accept. |
| `grant_vld` | A winner exists this cycle and is being offered. Low when nobody is eligible, and low while the locked agent is not asking or is masked. |
| `grant_rdy` | The consumer can take the winner's beat this cycle. Sampled every cycle, and may be raised independently of `grant_vld`. |
| `grant_data` | The offered beat's payload slice, `req_data[grant_id]`. Valid whenever `grant_vld` is high; don't-care otherwise. |
| `grant_id` | The offered beat's agent index. Valid whenever `grant_vld` is high; don't-care otherwise. |
| `grant_lock` | Pulse. Captures the agent winning this cycle and locks the arbiter onto it from the next cycle. Discarded if nobody is eligible that cycle; ignored while already locked. |
| `grant_unlock` | Pulse. Releases the lock from the next cycle. Takes priority over a simultaneous `grant_lock` in either state. |

---

## Behavior

**Eligibility.** `req_elig = req_vld & ~req_mask_lock`, where `req_mask_lock` is
`req_mask | ({N_AGENT{locked}} & ~locked_agent)` — the caller's mask, plus
everyone except the lock owner while a lock is in force. An agent must be asking
*and* unmasked to be considered. Everything below operates on the eligible set,
and because the lock lives *inside* that set, nothing downstream needs a lock
term: `grant_vld` is `|req_elig` whether locked or not.

**Picking the winner.** The pointer `rr_ptr` is a one-hot vector marking the agent
priority starts from. `~(rr_ptr - 1) & req_elig` keeps the pointer bit and
everything above it — the agents whose turn is still ahead. That group and the
full eligible set are concatenated into one `2 * N_AGENT` vector,
`{req_elig, req_elig_from_ptr}`, and a **single** `m_first_set` scanning from the
LSB picks the winner in one pass: the wrap candidates sit in the upper half, so
the scan reaches them only once the at-or-above group is exhausted. Since that
scan yields at most one set bit across the whole vector, folding the two halves
back together is a plain OR rather than a priority mux.

**Transfer.** `grant_vld & grant_rdy` is an accepted beat. On that cycle `req_rdy`
is the one-hot winner and the pointer rotates to one past the agent served
(`rr_ptr <= rotate_left(req_rdy)`). The pointer therefore tracks *service*, not
offers — an offer nobody took moves nothing. It resets to one-hot on agent 0, so
it holds a legal one-hot value in every state, reset included.

**Locking.** `grant_lock` captures the agent that is winning on that same cycle
and pins the arbiter to it from the next cycle until `grant_unlock`. While
locked:

- `grant_vld` follows only the locked agent — high when it is eligible, low when
  it goes silent or gets masked. Nobody else can win, and a stalled beat keeps
  the locked identity visible on the outputs (the lock is independent of the
  handshake).
- The pointer still advances on every accepted beat, locked ones included. A
  lock that delivered at least one beat therefore leaves its owner at the back
  of the order the instant it releases.
- A second `grant_lock` during a lock is ignored. The `~locked` term that does
  that is a guard rather than a requirement: with the lock folded into the mask
  the winner during a lock *is* the lock owner, so a re-capture would rewrite the
  same agent anyway.

**Locking on an idle cycle drops the lock, it does not arm it.** A `grant_lock`
asserted on a cycle with no eligible agent is discarded and the arbiter stays
unlocked: a winner must exist before a lock can name anyone. The cost falls on
the lock owner, which has to know traffic was present on the exact cycle it
asserted `grant_lock`.

**Unlock wins.** `grant_unlock` has unconditional priority over `grant_lock`.
Asserting both on the same cycle from the unlocked state leaves the arbiter
unlocked. After `grant_unlock`, a new transaction is possible one cycle later.

---

## Contract — what an integrator has to respect

**`grant_vld` is a revocable per-cycle offer, not a held one.** It is recomputed
combinationally every cycle, so a standing unaccepted offer may move or vanish
when the mask withdraws the winner, the requester drops `req_vld`, or a
higher-priority requester arrives. This is deliberate. The design stays
internally coherent because `grant_id`, `grant_data`, `req_rdy` and the pointer
update all come from the same winner in the same cycle. A consumer may read the
bus on a stalled beat, but must re-read it every cycle rather than latching it.

**The grant bus tracks the offer.** `grant_id` and `grant_data` are valid in
every cycle `grant_vld` is high, not only on the accept — both are selected by
the same one-hot winner. Neither depends on `grant_rdy`, so a consumer **may**
derive `grant_rdy` from `grant_vld`, `grant_id` or `grant_data` without closing a
combinational loop. What they do *not* offer is persistence: the offer is
revocable, so they may name a different agent next cycle.

**`req_rdy[i]` is the commit point.** High at a rising edge means the beat
transferred and cannot be un-sent. Before that, an agent may withdraw `req_vld`
freely — withdrawal takes the same path as `req_mask`: the winner is recomputed
that cycle and no state moves.

**Reset does not gate the outputs.** While `rst_n` is low the arbiter keeps
arbitrating, and a beat transfers if `grant_rdy` is high; only the pointer and
the lock are held at their reset values. Keeping traffic out during reset is the
integrator's job.

**`req_data[i]` must be stable while agent *i* has a standing offer**, since the
consumer may accept on any cycle.

---

## Guarantees

1. **Mutual exclusion.** At most one bit of `req_rdy` is set on any cycle, and
   `grant_id` is that bit's index.
2. **Zero latency.** An agent that raises `req_vld` unmasked, with nobody
   locked, is a candidate that same cycle.
3. **No phantom transfer.** `req_rdy` is all zero unless `grant_vld & grant_rdy`.
4. **Masked and silent agents never win.** `req_rdy & (req_mask | ~req_vld)` is
   always zero, inside a lock as well as outside it.
5. **Bounded wait.** An agent that holds `req_vld` high, stays unmasked, and is
   not starved by an unbounded lock waits at most `N_AGENT - 1` accepted beats
   before it is served: the pointer moves past a served agent, so nobody can be
   served twice before it comes round.
6. **Lock exclusivity.** While locked, no agent other than the lock owner ever
   sees `req_rdy` high.
7. **Offer stability.** If the inputs are unchanged, the beat was not accepted,
   and no lock or unlock took effect at the cycle boundary, `grant_vld`,
   `grant_id` and `grant_data` are all unchanged — no state can have moved, and
   every output is a combinational function of the inputs and that state.

Not guaranteed: that a standing `grant_vld` survives into the next cycle, nor
that the `grant_id`/`grant_data` accompanying it still name the same agent next
cycle (see the contract above), nor that an agent starved by a lock that never
releases is ever served.

---

## Edge cases

| Situation | Result |
| --- | --- |
| Nobody asking, or everybody masked | `grant_vld` low, `req_rdy` all zero, pointer and lock unchanged. |
| `grant_rdy` tied low | Offers appear and may drift; no beat ever transfers, the pointer never moves. |
| `grant_lock` on a cycle with no eligible agent | Dropped. The arbiter stays unlocked. |
| `grant_lock` while already locked | Ignored; the lock stays on its original owner. |
| `grant_lock` and `grant_unlock` together | Unlock wins, in either state. |
| Locked agent goes silent or is masked | `grant_vld` low, no beat moves, the lock is retained. |
| `N_AGENT = 1` | Legal. Degenerates to a mask-gated pass-through; `grant_id` is a 1-bit port that always reads 0. |
| Reset asserted with traffic flowing | Pointer returns to agent 0 and the lock clears, both immediately rather than on a clock edge; arbitration and transfers continue. |

---

## Build and simulate

Icarus Verilog, `-g2012` required — the RTL uses packed 2-D ports and a
`localparam` in the parameter port list.

```
cd sim
run.bat
```

or directly, from the project root:

```
iverilog -g2012 -o run.vvp tb/tb.v rtl/m_arb_rr.v rtl/m_assert.v rtl/m_ff.v \
    rtl/m_onehot2bin.v rtl/m_sr_ff.v rtl/m_mux_one_hot.v rtl/m_first_set.v
vvp run.vvp
```

`tb.v` dumps `tb.vcd` into the working directory. It holds one test per
`initial` block and runs one at a time — comment out the tests you are not
running, since every `initial` block starts at t=0 and would otherwise drive the
same stimulus signals concurrently.
