// A memory host for the submitted chip's processor. It knows ONLY what the pins have shown. The RTL and the gate netlist use this same file.
// It reads uo_out and uio_out[1:0]; it drives ui_in, uio_in[6] (sof) and rst_n. Nothing is read from inside the design.
//
// +dir=D       D/image.hex (pairs: address, word) and D/taddr.hex (the addresses of the model's trace)
// +n=N         stop after N finished transactions, or after +cap=C cycles
// +clocked=0|1 0: the host answers in the same cycle, after it has seen that cycle's pins
//              1: it samples the pins at the clock edge, and what it drives in a cycle depends on earlier cycles only
// +guess=0..3  address bytes that the pins have not shown yet are taken as: 0 zero | 2 last fetch + 4, last load
//              | 3 the model's trace: a host with its own copy of the processor, which needs no pin at all
// +pulse=0..2  sof for one cycle in phase 2 of a fetch or load loop: 0 never | 1 always, once for each fetch or load
//              | 2 only if a byte that was already served came from a wrong address
// +hold=H      keep that sof high for 0 to H more cycles (random), with random bytes on ui_in: a memory that needs time
// +soak=P      besides, sof at random in P of 256 cycles, in any phase of any loop
// +every=T     sof in one cycle of every T, whatever the loop is
// +seed=S      for the random choices of +hold and +soak
`timescale 1ns/1ps
`default_nettype none
module tb;
  reg clk = 0, rst_n = 0, sof = 1;
  reg  [7:0] ui = 0;
  wire [7:0] uo, uio_out, uio_oe;
  wire [7:0] uio_in = {1'b0, sof, 6'b0};
`ifdef GATES
  supply1 VPWR; supply0 VGND;
`endif
  tt_um_saltworks_ndf_c32 dut (
`ifdef GATES
    .VPWR(VPWR), .VGND(VGND),
`endif
    .ui_in(ui), .uo_out(uo), .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
    .ena(1'b1), .clk(clk), .rst_n(rst_n));

  // ---- the memory: a hash table of words, so that an image scattered over 16 MiB takes little room --------------------------------------
  localparam SLOTS = 8192;
  reg [31:0] img [0:2*SLOTS-1];
  reg [29:0] key [0:SLOTS-1];
  reg [31:0] val [0:SLOTS-1];
  reg        full [0:SLOTS-1];

  function integer slot(input [29:0] a);           // where word a is, or the free place where it would go
    integer s;                                     // Icarus can not index an array with the function's own name
    begin
      s = ({2'b00, a} * 32'h9E3779B1) >> 19;
      while (full[s] && key[s] != a) s = (s + 1) % SLOTS;
      slot = s;
    end
  endfunction

  // A word that nobody wrote reads as a pattern in which every byte depends on the whole address.
  function [31:0] read(input [31:0] a);
    reg [31:0] m;
    begin
      m = {2'b00, a[31:2]} + 1;
      m = (m ^ (m >> 16)) * 32'h85EBCA6B; m = (m ^ (m >> 13)) * 32'hC2B2AE35; m = m ^ (m >> 16);
      read = full[slot(a[31:2])] ? val[slot(a[31:2])] : m;
    end
  endfunction

  task write(input [31:0] a, input [31:0] d);
    integer s;
    begin s = slot(a[31:2]); full[s] = 1; key[s] = a[31:2]; val[s] = d; end
  endtask

  // ---- what the host knows --------------------------------------------------------------------------------------------------------------
  localparam F = 2'd1, L = 2'd2, S = 2'd3;         // the kinds of loop, as the type pins show them in phase 0
  reg [31:0] taddr [0:300000];
  integer clocked, guess, pulse, hold, soak, every, seed, n, cap, done, cyc, i, npulse, gap, maxgap, bad, errs, h, seen, kept, begun, ofstores;
  reg [1023:0] dir;
  reg [1:0]  p;                                    // the phase, counted by the host from its own sof
  reg [1:0]  kind;                                 // the kind of this loop, and whether the host has seen it yet
  reg        known;
  reg [31:0] K;                                    // the address bytes seen in this loop, `seen` of them; `kept` at the start of this pass
  reg        beat;                                 // a store's second loop
  reg [31:0] saddr, lastF, lastL, A, W, R;
  reg [31:0] used [0:3];                           // the address from which each byte of this pass was served
  reg [7:0]  o;
  reg [1:0]  t;

  task address;                                    // A: the address that the host would use now
    begin
      if (guess == 3)                A = taddr[done];
      else if (guess == 0)           A = 0;
      else if (known && kind == L)   A = lastL;
      else                           A = done != 0 ? lastF + 4 : 0;
      for (i = 0; i < seen; i = i + 1) A[8*i +: 8] = K[8*i +: 8];
    end
  endtask

  task drive;
    begin
      address; used[p] = A; R = read(A); W[8*p +: 8] = R[8*p +: 8]; ui = R[8*p +: 8];
      sof = 0;
      if (p == 0 && h > 0) begin sof = 1; ui = $random(seed); end
      else if (p == 2 && kept < 3 && known && (kind == F || kind == L)) begin
        if (pulse == 1) sof = 1;
        if (pulse == 2 && seen >= 3 && (((used[0] ^ K) & 32'h00fffffc) != 0 || ((used[1] ^ K) & 32'h00fffffc) != 0)) sof = 1;
      end
      if (soak != 0 && ($random(seed) & 255) < soak) sof = 1;
      if (every != 0 && cyc % every == every - 1) sof = 1;
    end
  endtask

  task error(input [255:0] what);
    begin errs = errs + 1; if (errs < 4) $display("PIN ERROR, cycle %0d: %0s", cyc, what); end
  endtask

  task look;                                       // take this cycle's pins into account
    begin
      o = uo; t = uio_out[1:0];
      if (^{o, t} === 1'bx) error("unknown value");
      if (p == 0) begin
        if (known && kind !== t) error("the same loop came again with another type");
        kind = t; known = 1;
      end else if (t !== p) error("the phase pins do not show the phase");
      if (seen > p && K[8*p +: 8] !== o) error("the same loop came again with another address");
      K[8*p +: 8] = o; if (seen < p + 1) seen = p + 1;
    end
  endtask

  task loop_done;                                  // the loop has run through phase 3
    begin
      if (kind == S && !beat) begin if (!sof) begin beat = 1; saddr = K; end end
      else begin
        if (kind == S) begin $display("S %h %h", saddr, K); write(saddr, K); beat = 0; end
        else begin
          $display("%s %h %h", kind == F ? "F" : kind == L ? "L" : "?", K, W);
          if (kind == F) lastF = K; else lastL = K;
          R = read(K);
          if (W !== R) begin
            bad = bad + 1;
            if (bad == 1) $display("FIRST WRONG transaction %0d", done);
          end
        end
        if (kind == S) ofstores = ofstores + cyc - begun;
        begun = cyc; done = done + 1;
      end
      known = 0; seen = 0;
    end
  endtask

  initial begin
    if (!$value$plusargs("clocked=%d", clocked)) clocked = 0;
    if (!$value$plusargs("guess=%d", guess)) guess = 0;
    if (!$value$plusargs("pulse=%d", pulse)) pulse = 0;
    if (!$value$plusargs("hold=%d", hold)) hold = 0;
    if (!$value$plusargs("soak=%d", soak)) soak = 0;
    if (!$value$plusargs("every=%d", every)) every = 0;
    if (!$value$plusargs("seed=%d", seed)) seed = 1;
    if (!$value$plusargs("n=%d", n) || n > 300000) $fatal(1, "give +n, at most 300000");
    if (!$value$plusargs("cap=%d", cap)) cap = 40 * n + 1000;
    if (!$value$plusargs("dir=%s", dir)) $fatal(1, "give +dir");
    for (i = 0; i < SLOTS; i = i + 1) full[i] = 0;
    $readmemh({dir, "/image.hex"}, img);
    $readmemh({dir, "/taddr.hex"}, taddr, 0, n - 1);
    for (i = 0; i < SLOTS && img[2*i] !== 32'bx; i = i + 1) write(img[2*i], img[2*i + 1]);
    if (i == 0 || i > SLOTS/2) $fatal(1, "%0d words in the image", i);
    done = 0; cyc = 0; begun = 0; ofstores = 0; npulse = 0; gap = 0; maxgap = 0; bad = 0; errs = 0; h = 0;
    p = 0; known = 0; kind = 0; seen = 0; kept = 0; beat = 0; lastF = 0; lastL = 0; K = 0; W = 0; saddr = 0;
    for (i = 0; i < 6; i = i + 1) begin            // six edges; at the last two rst_n is high and sof still is
      #30 clk = 1; #30 clk = 0;
      if (i == 3) #1 rst_n = 1;
    end
    while (done < n && cyc < cap && errs < 20) begin
      #5;                                          // clk is low, and the pins have settled since the last edge
      if (clocked) begin drive; #20 look; end
      else begin look; drive; #20 if (uo !== o || uio_out[1:0] !== t) error("the pins follow ui_in or sof within a cycle"); end
      #5 clk = 1;
      cyc = cyc + 1;
      if (sof) begin npulse = npulse + 1; if (gap > maxgap) maxgap = gap; gap = 0; end else gap = gap + 1;
      if (p == 3) begin loop_done; kept = 0; h = 0; p = 0; if (sof) beat = 0; end
      else if (sof) begin                          // the loop starts again, and a store starts again with its address
        if (h > 0 && p == 0) h = h - 1; else if (hold > 0) h = $unsigned($random(seed)) % (hold + 1);
        if (kind == S) seen = 0;
        kept = seen; p = 0; beat = 0;
      end else p = p + 1;
      #30 clk = 0;
    end
    if (gap > maxgap) maxgap = gap;
    $display("END done %0d cycles %0d stores %0d sof %0d longest %0d wrong %0d errors %0d", done, cyc, ofstores, npulse, maxgap, bad, errs);
    $finish;
  end
endmodule
