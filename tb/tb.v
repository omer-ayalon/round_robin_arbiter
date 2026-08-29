/*
 * Author: Omer Ayalon
 *
 * Testbench skeleton. Fill in the TODOs: DUT params, IO, the DUT instance,
 * the checker, and the stimulus. The process structure (clk, reset, watchdog,
 * setup/stimulus handshake) and the pass/fail banners are ready to use.
 *
 * Idioms baked in (each learned the hard way):
 *  - Each concern is its own top-level process (clk gen, stimulus, checker,
 *    control, watchdog) running in parallel -- not one sequential script.
 *  - Sync flags are initialised to 0 at DECLARATION. A `while (~flag)` guard
 *    reads an x flag as false and falls straight through without waiting, so an
 *    uninitialised flag makes the stimulus start during reset/setup.
 *  - Every stimulus-loop iteration advances exactly one cycle (the else
 *    @(negedge clk)), so an unbounded loop can never spin in zero sim time.
 */

module tb;

/////////////////////////////////////////////////////////
// params
/////////////////////////////////////////////////////////

localparam WATCHDOG = 10000;
localparam N_AGENT = 4;
localparam DATA_WDT = 8;    // >1 so the payload path is actually visible
localparam LA = (N_AGENT == 1) ? 1 : $clog2(N_AGENT);

/////////////////////////////////////////////////////////
// IO
/////////////////////////////////////////////////////////

reg                                     clk;
reg                                     rst_n;

reg     [N_AGENT-1:0]                   req_vld;
wire    [N_AGENT-1:0]                   req_rdy;
reg     [N_AGENT-1:0]                   req_mask;
reg     [N_AGENT-1:0][DATA_WDT-1:0]     req_data;

wire                                    grant_vld;
reg                                     grant_rdy;
wire    [DATA_WDT-1:0]                  grant_data;    // was implicitly a 1-bit wire
reg                                     grant_lock;
reg                                     grant_unlock;
wire    [LA-1:0]                        grant_id;


integer errors    = 0;
integer num_ticks = 500;
integer i;

/////////////////////////////////////////////////////////
// DUT
/////////////////////////////////////////////////////////

m_arb_rr #(
    .N_AGENT(N_AGENT),
    .DATA_WDT(DATA_WDT)
) dut (
    .clk(clk),
    .rst_n(rst_n),
    .req_vld(req_vld),
    .req_rdy(req_rdy),
    .req_mask(req_mask),
    .req_data(req_data),
    .grant_vld(grant_vld),
    .grant_rdy(grant_rdy),
    .grant_data(grant_data),
    .grant_lock(grant_lock),
    .grant_unlock(grant_unlock),
    .grant_id(grant_id)
);

/////////////////////////////////////////////////////////
// clk
/////////////////////////////////////////////////////////

always #1 clk = ~clk;

/////////////////////////////////////////////////////////
// checker
/////////////////////////////////////////////////////////

// Payload consistency, checked only where the bus is defined. grant_id and
// grant_data are don't-care unless grant_vld & grant_rdy, so a stalled beat is
// not a violation -- it is outside the contract.
always @(posedge clk) begin
    if (rst_n & grant_vld & grant_rdy & (grant_data !== req_data[grant_id])) begin
        $display("  [%0t] ERROR: accepted beat on agent %0d carried grant_data=%h, expected %h",
                 $time, grant_id, grant_data, req_data[grant_id]);
        errors = errors + 1;
    end
end

// one line per cycle, so the bus is readable without opening the waves
always @(posedge clk)
    if (rst_n)
        $display("  [%0t] vld=%b rdy=%b id=%0d | grant_data=%h  req_data[id]=%h  req_rdy=%b  %s",
                 $time, grant_vld, grant_rdy, grant_id, grant_data, req_data[grant_id], req_rdy,
                 (grant_vld & ~grant_rdy) ? "<- stalled, bus don't-care" : (grant_vld & grant_rdy) ? "<- accepted" : "");

/////////////////////////////////////////////////////////
// helpers
/////////////////////////////////////////////////////////

task do_reset;
    begin
        rst_n = 1'b0;
        req_vld = {N_AGENT{1'b0}};
        req_mask = {N_AGENT{1'b0}};
        grant_rdy = 1'b0;
        grant_lock = 1'b0;
        grant_unlock = 1'b0;
        @(negedge clk);
        rst_n = 1'b1;
    end
endtask

task change_req_vld;
    input   [N_AGENT-1:0]   req_vld_in;
    begin
        req_vld = req_vld_in;
        @(negedge clk);
    end
endtask

/////////////////////////////////////////////////////////
// WAVES
/////////////////////////////////////////////////////////

initial begin
    $dumpfile("tb.vcd");
    $dumpvars(0, tb);
end

/////////////////////////////////////////////////////////
// watchdog
/////////////////////////////////////////////////////////

initial begin
    #(WATCHDOG);
    $display("  [FAIL] watchdog timeout - the test never completed");
    print_error;
    $finish;
end

/////////////////////////////////////////////////////////
// INIT
/////////////////////////////////////////////////////////

initial begin
    clk   = 0;
    rst_n = 0;
    
    req_vld = 0;
    req_mask = {N_AGENT{1'b0}};
    for (i = 0; i < N_AGENT; i = i + 1) req_data[i] = 8'hA0 + i;   // A0, A1, A2, A3

    grant_rdy = 0;
    grant_lock = 0;
    grant_unlock = 0;
end

/////////////////////////////////////////////////////////
// TEST
/////////////////////////////////////////////////////////

// One test per initial block, one test at a time: every initial block starts at
// t=0 and runs concurrently, so a second active test would drive the same
// stimulus signals as this one.
//
// TEST: payload on the accept. Agent 1 alone asks and the consumer refuses the
// beat for three cycles, then takes it. The three stalled cycles are outside the
// contract -- only the accepted beat has to carry A1.
initial begin
    @(negedge clk);
    do_reset;

    repeat (2) @(negedge clk);

    $display("--- agent 1 asking, consumer stalls three cycles then accepts ---");
    grant_rdy = 1'b0;
    change_req_vld(4'b0010);
    repeat (2) @(negedge clk);      // three stalled cycles in total

    grant_rdy = 1'b1;               // now take it
    @(negedge clk);

    grant_rdy = 1'b0;
    change_req_vld(4'b0000);
    repeat (2) @(negedge clk);

    // same thing with a different winner, so the zero is not mistaken for A0
    $display("--- agents 2 and 3 asking, consumer stalls ---");
    change_req_vld(4'b1100);
    repeat (2) @(negedge clk);

    grant_rdy = 1'b1;
    repeat (2) @(negedge clk);
    grant_rdy = 1'b0;
    change_req_vld(4'b0000);

    repeat (3) @(posedge clk);

    if (errors == 0) print_pass;
    else             print_fail;
    $finish;
end

/////////////////////////////////////////////////////////
//  PRINT TASKS
/////////////////////////////////////////////////////////

// https://patorjk.com/software/taag/#p=display&f=ANSI%20Regular&t=error
// https://patorjk.com/software/taag/#p=display&f=Old%20Banner&t=error

task print_no_check;
begin
$display(" #     # #######        #####  #     # #######  #####  #    #  ");
$display(" ##    # #     #       #     # #     # #       #     # #   #   ");
$display(" # #   # #     #       #       #     # #       #       #  #    ");
$display(" #  #  # #     #       #       ####### #####   #       ###     ");
$display(" #   # # #     #       #       #     # #       #       #  #    ");
$display(" #    ## #     #       #     # #     # #       #     # #   #   ");
$display(" #     # #######        #####  #     # #######  #####  #    #  ");
end
endtask

task print_fail;
begin
$display("%c[1;31m",27);
$display(" ######   ##   # #      ");
$display(" #       #  #  # #      ");
$display(" #####  #    # # #      ");
$display(" #      ###### # #      ");
$display(" #      #    # # #      ");
$display(" #      #    # # ###### ");
$display("%c[0m",27);
$display("UVM TEST FAILED");
end
endtask

task print_error;
begin
$display(" ###### #####  #####   ####  #####  ");
$display(" #      #    # #    # #    # #    # ");
$display(" #####  #    # #    # #    # #    # ");
$display(" #      #####  #####  #    # #####  ");
$display(" #      #   #  #   #  #    # #   #  ");
$display(" ###### #    # #    #  ####  #    # ");
$display("UVM TEST FAILED");
end
endtask

task print_pass;
begin
$display("%c[1;32m",27);
$display(" #####    ##    ####   ####  ");
$display(" #    #  #  #  #      #      ");
$display(" #    # #    #  ####   ####  ");
$display(" #####  ######      #      # ");
$display(" #      #    # #    # #    # ");
$display(" #      #    #  ####   ####  ");
$display("%c[0m",27);
$display("UVM TEST PASSED");
end
endtask

endmodule
