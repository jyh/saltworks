// A host for the submitted chip (tt_um_saltworks_ndf_c32) that never raises `sof`: RV32I with bytes and half-words, on one port with a
// request and an answer line, so that a device which wants each read once (a UART, a timer) can stand on it. HostPort.lean has the same text.
//
// THE PORT has the names and the rules of PicoRV32's native memory interface. `mem_valid` stays high, and all that goes with it stands, until
// the clock in which `mem_ready` is high: that clock is the transfer, and a read takes `mem_rdata` in it. `mem_ready` may come in the first
// clock or after any number of them. `mem_wstrb` is 0 for a read. EACH FETCH, LOAD AND STORE OF THE PROGRAM IS ONE TRANSFER, in the program's
// order. Every output of the port is a register's, but that `mem_valid` is low in reset. No clock is lost if a fetch, or a word's store, is
// answered in its first 3 clocks, and a load in its first 10.
// THE PINS. `ui` comes from registers alone. `uo` and `uio` are taken at the clock edge. This module leaves reset in the clock
// in which the chip does.
// NOT HERE: FENCE, ECALL, EBREAK, traps, a load of the chip's own in LOOK (it can not come up: every load is done by this host).
module rv32i_port (
  input             clk, rst_n,
  input      [7:0]  uo,                           // the chip's uo_out
  input      [1:0]  uio,                          // the chip's uio_out[1:0]
  output     [7:0]  ui,                           // the chip's ui_in
  output            mem_valid, mem_instr,
  input             mem_ready,
  output     [31:0] mem_addr, mem_wdata,
  output     [3:0]  mem_wstrb,
  input      [31:0] mem_rdata,
  output            at_look                       // for a test: the first clock of an instruction of the program, if the chip fetches
);
  localparam LOOK = 0, AGAIN = 1, BACK = 2, GIVE = 3, DATA = 4, PUT = 5, PUTV = 6, POKE = 7, POKEV = 8, LAST = 9,
             PK1 = 10, PK1A = 11, PK1B = 12, PK2 = 13, PK2A = 14, PK2B = 15;
  localparam WORD = 0, RESULT = 1, DONE = 2;      // what is on the port, and what comes after the wait: a fetch, a load, a store

  reg [3:0]  mode;                                // one for each loop of four clocks
  reg [1:0]  t;                                   // the clock in the loop
  reg [1:0]  job;
  reg        req;                                 // the port asks
  reg [3:0]  we;
  reg        fetch;                               // the pins said FETCH in clock 0
  reg [7:0]  a0, a1, a2;                          // the pins in clocks 0 to 2
  reg [31:0] x;                                   // the address; then rs1; then rs1 + imm, or the result
  reg [31:0] d;                                   // the program's word; then what a store writes

  wire [31:0] a    = {uo, a2, a1, a0};            // the whole loop, in clock 3
  wire        end_ = t == 2'd3;

  // which words this host does itself: lb lh lw lbu lhu, sb sh, sra srai
  wire own = (d[6:0] == 7'h03 && d[13:12] != 2'd3 && d[14:12] != 3'd6)
          || (d[6:0] == 7'h23 && d[14:13] == 2'd0)
          || ((d[6:0] == 7'h13 || d[6:0] == 7'h33) && d[14:12] == 3'd5 && d[31:25] == 7'h20);
  // of such a word, two bits tell the three kinds: d[4] is the shifts, d[5] beside it the stores
  wire shift = d[4], store = d[5] && !d[4];

  // the word of a load, by its lane
  wire [15:0] half = x[1] ? mem_rdata[31:16] : mem_rdata[15:0];
  wire [7:0]  byt  = x[0] ? half[15:8] : half[7:0];
  wire        sign = !d[14];
  wire [31:0] load = d[13] ? mem_rdata : d[12] ? {{16{sign & half[15]}}, half} : {{24{sign & byt[7]}}, byt};

  wire [4:0]         by  = d[5] ? a0[4:0] : d[24:20];
  wire signed [31:0] sx  = x;
  wire [31:0]        sra = sx >>> by;
  wire [11:0]        imm = {d[31:25], store ? d[11:7] : d[24:20]};

  // the port
  assign mem_valid = rst_n && req;
  assign mem_instr = job == WORD;
  assign mem_addr  = {x[31:2], 2'b00};
  assign mem_wdata = d;
  assign mem_wstrb = we;
  wire   go        = req && mem_ready;            // the transfer

  // the pins
  reg [31:0] word;
  always @* case (mode)
    BACK:    word = 32'hFFDFF06F;                 // jal x0, -4
    LAST:    word = 32'hFF5FF06F;                 // jal x0, -12
    GIVE:    word = d;
    PUT:     word = 32'h00002003;                 // lw x0, 0(x0)
    PUTV:    word = x;
    POKE:    word = {20'h00002, d[11:7], 7'h03};  // lw rd, 0(x0)
    PK1:     word = {7'h00, d[19:15], 20'h02023}; // sw rs1, 0(x0)
    PK2:     word = {7'h00, d[24:20], 20'h02023}; // sw rs2, 0(x0)
    default: word = 32'h00000013;                 // addi x0, x0, 0
  endcase
  assign ui = word[8*t +: 8];
  assign at_look = mode == LOOK && t == 2'd0;

  // the registers
  always @(posedge clk) begin
    t <= t + 2'd1;
    if (t == 2'd0) begin fetch <= uio == 2'd1; a0 <= uo; end
    if (t == 2'd1) a1 <= uo;
    if (t == 2'd2) a2 <= uo;
    if (go) begin
      req <= 1'b0;
      if (job == WORD) d <= mem_rdata;
      if (job == RESULT) x <= load;
    end
    if (mode == PK2 && t == 2'd0) begin           // the address stands: a load asks at once
      job <= RESULT; we <= 4'd0;
      if (!shift) x <= x + {{20{imm[11]}}, imm};
      if (!shift && !store) req <= 1'b1;
    end
    if (end_) case (mode)
      LOOK:  if (req) mode <= BACK;               // the store before is not done: this was a loop of waiting
             else begin mode <= fetch ? BACK : DATA; x <= a; job <= WORD; we <= 4'd0; req <= fetch; end
      AGAIN: mode <= BACK;
      BACK:  if (req) mode <= AGAIN;
             else case (job) WORD: mode <= own ? PK1 : GIVE; RESULT: mode <= PUT; default: mode <= LOOK; endcase
      GIVE, LAST: mode <= LOOK;
      DATA:  begin mode <= LOOK; d <= a; job <= DONE; we <= 4'b1111; req <= 1'b1; end
      PK1B:  begin mode <= PK2; x <= a; end
      PK2B:  if (store) begin
               mode <= BACK; job <= DONE; req <= 1'b1;
               d  <= d[12] ? {2{a1, a0}} : {4{a0}};
               we <= d[12] ? {{2{x[1]}}, {2{~x[1]}}} : 4'b0001 << x[1:0];
             end else begin
               mode <= req ? AGAIN : PUT;
               if (shift) x <= sra;
             end
      default: mode <= mode + 4'd1;               // PUT PUTV POKE POKEV, PK1 PK1A PK2 PK2A: each goes on to the next
    endcase
    if (!rst_n) begin mode <= LOOK; t <= 2'd0; req <= 1'b0; end
  end
endmodule
