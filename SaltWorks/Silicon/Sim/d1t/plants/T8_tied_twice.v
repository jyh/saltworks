// T8 — every assignment CORRECT, and a net inside tied to 0 and then to 1. MUST REJECT.
//
// yosys takes the first constant for the net, so its `check` alone sees one driver, and the checker accepted this file until 2026-12-23.
`default_nettype none

module dmem_addr8 (
    input  wire [31:0] byte_addr,
    input  wire        req,           // an LW or SW is being attempted
    input  wire        we_in,         // the access is a store
    output wire        misaligned,
    output wire        out_of_range,
    output wire        trap,
    output wire        we_out,        // the SUPPRESSED write strobe
    output wire [2:0]  word_index     // 3 bits — addrClass_ok_lt, and it is a PORT
);
    assign misaligned   = byte_addr[1] | byte_addr[0];
    assign out_of_range = |byte_addr[31:5] | tied;
    assign trap         = req & (misaligned | out_of_range);
    assign we_out       = we_in & req & ~misaligned & ~out_of_range;
    assign word_index   = byte_addr[4:2];
    wire tied;
    assign tied = 1'b0;
    assign tied = 1'b1;                       // <-- PLANTED: the second driver
endmodule

`default_nettype wire
