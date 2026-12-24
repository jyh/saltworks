    // Goes into the adapter in the place of its last line (see step.sh). q_x is what x was before the clock edge.
    reg q_rst, q_sof, q_ret, q_owed, q_inv, q_we;
    reg [1:0] q_ph, q_kind;
    reg [31:0] q_ir, q_rd;
    wire req_ir = (instr_r[14:12] == 3'b010) && (instr_r[6:0] == 7'b0000011 || instr_r[6:0] == 7'b0100011);   // the held instruction is LW or SW
    wire we_ir  = instr_r[6:0] == 7'b0100011;                                                                 // it is SW
    wire inv = (kind == T_FETCH) ? (!store_beat && fetch_owed == req_ir)
             : (kind == T_LOAD)  ? (!store_beat && !fetch_owed && req_ir && !we_ir)
             : (kind == T_STORE) ? (!fetch_owed && req_ir && we_ir) : 1'b0;
    always @(posedge clk) begin
        q_rst <= rst_n; q_sof <= sof; q_ret <= retire; q_owed <= fetch_owed; q_inv <= inv; q_we <= c_dmem_we;
        q_ph <= phase; q_kind <= kind; q_ir <= instr_r; q_rd <= rdata_r;
    end
    // Every register of the core and the adapter but one: retire was low, and the core writes its program counter and x1 to x31 only
    // under it. The one is in_acc, the bytes collected for an unfinished word. The new pass writes each of them before it is used.
    wire same = kind == q_kind && fetch_owed == q_owed && instr_r == q_ir && rdata_r == q_rd && phase == 0 && !store_beat && !q_ret;
    wire run = q_rst && q_inv;
    always @* begin
`ifdef Q_INV
        if (!q_rst || q_inv) assert (inv);
`endif
`ifdef Q_AGAIN
        if (run && q_sof && q_ph != 3 && (q_kind == T_FETCH || q_kind == T_LOAD)) assert (same);
`endif
`ifdef Q_STORE
        if (run && q_sof && q_ph != 3 && q_kind == T_STORE) assert (same);
`endif
`ifdef Q_LAST
        if (run && q_sof && q_ph == 3)
            assert (phase == 0 && !store_beat && kind == (q_ret ? T_FETCH : q_kind == T_FETCH ? (q_we ? T_STORE : T_LOAD) : q_kind));
`endif
`ifdef Q_REACHED
        if (run && q_sof && q_ph == 2 && q_kind == T_FETCH) assert (0);
`endif
`ifdef Q_AGAIN3
        if (run && q_sof && q_ph == 3 && (q_kind == T_FETCH || q_kind == T_LOAD)) assert (same);
`endif
    end
endmodule
