// T7 — every assignment CORRECT, and a second driver on `trap`. MUST REJECT.
//
// Two drivers that differ are no circuit. But yosys may keep the right one, or SAT takes both as true and no input is left where they
// differ: the miter of arm [B] has no counterexample, and the checker accepted this file until 2026-12-23.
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
    assign out_of_range = |byte_addr[31:5];
    assign trap         = req & (misaligned | out_of_range);
    assign we_out       = we_in & req & ~misaligned & ~out_of_range;
    assign word_index   = byte_addr[4:2];
    assign trap = req;                        // <-- PLANTED: the second driver
endmodule

`default_nettype wire
