/**
 * @file m_first_set.v
 *
 * Isolates the first set bit of an input vector and returns it as a one-hot
 * vector. The scan direction is selectable, so the winner is either the
 * lowest or the highest set bit. Purely combinational; an all-zero input
 * gives an all-zero output.
 *
 * @param  WIDTH      Width of the input and output vectors, in bits.
 * @param  MSB_FIRST  Scan direction. 0 scans from the LSB, so the lowest set
 *                    bit wins. 1 scans from the MSB, so the highest set bit
 *                    wins.
 *
 * @input  in         Vector to search for a set bit.
 *
 * @output first_set  One-hot vector marking the winning bit, all zeros when
 *                    in is all zeros.
 *
 * Implemented by bit-reversing the input when MSB_FIRST is set, isolating the
 * lowest set bit with in & (~in + 1), then reversing the result back, so a
 * single lowest-set-bit network serves both directions.
 */
module m_first_set #(
    parameter WIDTH = 4,
    parameter MSB_FIRST = 0
)(
    input   [WIDTH-1:0]     in,
    output  [WIDTH-1:0]     first_set    
);

/////////////////////////////////////////////////////////
// wire
/////////////////////////////////////////////////////////

wire        [WIDTH-1:0]     in_reverse;
wire        [WIDTH-1:0]     first_set_reverse;

/////////////////////////////////////////////////////////
// input bit-reverse
/////////////////////////////////////////////////////////

generate
    for (genvar i = 0; i<WIDTH; i=i+1) begin : g_in_reverse
        if (MSB_FIRST) begin
            assign in_reverse[i] = in[WIDTH-i-1];
        end else begin
            assign in_reverse[i] = in[i];
        end
    end
endgenerate

/////////////////////////////////////////////////////////
// first_set
/////////////////////////////////////////////////////////

assign first_set_reverse = in_reverse & (~in_reverse +1);

/////////////////////////////////////////////////////////
// output bit-reverse
/////////////////////////////////////////////////////////

generate
    for (genvar i = 0; i<WIDTH; i=i+1) begin : g_out_reverse
        if (MSB_FIRST) begin
            assign first_set[i] = first_set_reverse[WIDTH-i-1];
        end else begin
            assign first_set[i] = first_set_reverse[i];
        end
    end
endgenerate

endmodule
