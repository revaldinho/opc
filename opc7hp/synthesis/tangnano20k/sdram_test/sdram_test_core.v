// sdram_test_core.v - SDRAM bring-up test: sdram_ctrl.v (../../../system) and a tester that writes a
// pattern to N_WORDS words, reads them all back and checks each one, then reports over the UART
// (8N1, DIV clocks a bit) and starts again with the next pattern. The pattern holds the word's
// address, {a[20:0], a[10:0]}, inverted on odd passes and with the pass number in its top byte, so
// stuck data bits, address lines and aliasing all show. Each word read is checked as captured 2, 2.5,
// 3, 3.5 and 4 SDRAM cycles after its READ (the controller's rdata_e, rdata_h, rdata, rdata_i and
// rdata_l with the default CAP_T, 3 SDRAM cycles; CAP_T moves them all), so the report shows the
// window in which the data is valid. CLK_KHZ, RATIO (the SDRAM at clk / RATIO), CAP_T and SCLK_PH
// are the controller's (sdram_ctrl.v). After the banner "SDRAM
// test", one line a pass, in hex:
//   P<pass> 2<errors at 2> h<at 2.5> 3<at 3> i<at 3.5> 4<at 4> A<first bad address> G<got> X<expected>
// (the last three for the capture at 3 cycles; A is FFFFFFFF if there were none).
// leds (active high here): 0 pass parity, 1 an error at 2 cycles, 2 writing, 3 reading, 5 ready.
module sdram_test_core #(parameter N_WORDS = 1 << 21, DIV = 469, CLK_KHZ = 54000, RATIO = 1, CAP_T = 3 * RATIO,
                         SCLK_PH = RATIO, INIT_US = 200) (
  input clk, input rst_n, output tx, output [5:0] leds,
  output sdram_clk, output sdram_cke, output sdram_cs_n, output sdram_ras_n, output sdram_cas_n,
  output sdram_we_n, output [10:0] sdram_addr, output [1:0] sdram_ba, output [3:0] sdram_dqm,
  inout [31:0] sdram_dq);

  reg         req = 1'b0, we = 1'b0;
  reg  [20:0] a = 0;
  wire [31:0] rdata, rdata_e, rdata_l, rdata_h, rdata_i;
  wire        ack, ready;
  sdram_ctrl #(.CLK_KHZ(CLK_KHZ), .RATIO(RATIO), .CAP_T(CAP_T), .SCLK_PH(SCLK_PH), .INIT_US(INIT_US)) ctrl(
    .clk(clk), .rst_n(rst_n), .req(req), .we(we), .addr(a), .wdata(pat(a, pass)), .ack(ack),
    .rdata(rdata), .rdata_e(rdata_e), .rdata_l(rdata_l), .rdata_h(rdata_h), .rdata_i(rdata_i), .ready(ready),
    .sdram_clk(sdram_clk), .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n),
    .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_addr(sdram_addr), .sdram_ba(sdram_ba),
    .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq));

  function [31:0] pat(input [20:0] aa, input [31:0] p);
    pat = {aa, aa[10:0]} ^ {32{p[0]}} ^ {p[8:1], 24'h0};
  endfunction

  // the tester
  localparam W_READY = 0, W_BANNER = 1, W_WRITE = 2, W_READ = 3, W_CMP1 = 4, W_CMP2 = 5, W_REPORT = 6;
  reg  [2:0]  st = W_READY;
  reg  [31:0] pass = 0, err2 = 0, errh = 0, err3 = 0, erri = 0, err4 = 0, bad_a = 32'hFFFFFFFF, bad_g = 0, bad_x = 0;
  reg         any_err = 1'b0;
  reg  [1:0]  cmp_wait = 0;
  reg         prt = 1'b0, banner = 1'b0;       // start the printer: the banner, or a report line
  wire        prt_busy;
  wire        last = a == N_WORDS - 1;
  always @(posedge clk)
    if (!rst_n) begin
      st <= W_READY; req <= 1'b0; a <= 0; pass <= 0; prt <= 1'b0;
    end else begin
      prt <= 1'b0;
      case (st)
        W_READY: if (ready) begin prt <= 1'b1; banner <= 1'b1; st <= W_BANNER; end
        W_BANNER: if (!prt && !prt_busy) begin a <= 0; we <= 1'b1; req <= 1'b1; st <= W_WRITE; end
        W_WRITE: if (ack) begin
          if (last) begin a <= 0; we <= 1'b0; {err2, errh, err3, erri, err4} <= 0; bad_a <= 32'hFFFFFFFF; st <= W_READ; end
          else a <= a + 1'b1;
        end
        W_READ: if (ack) begin req <= 1'b0; cmp_wait <= RATIO - 1; st <= W_CMP1; end
        W_CMP1: if (cmp_wait == 0) st <= W_CMP2; else cmp_wait <= cmp_wait - 1'b1;  // (rdata_i, rdata_l come later)
        W_CMP2: begin                           // (!== so that x and z count in simulation)
          if (rdata_e !== pat(a, pass)) err2 <= err2 + 1'b1;
          if (rdata_h !== pat(a, pass)) errh <= errh + 1'b1;
          if (rdata_i !== pat(a, pass)) erri <= erri + 1'b1;
          if (rdata_l !== pat(a, pass)) err4 <= err4 + 1'b1;
          if (rdata !== pat(a, pass)) begin
            err3 <= err3 + 1'b1; any_err <= 1'b1;
            if (bad_a == 32'hFFFFFFFF) begin bad_a <= a; bad_g <= rdata; bad_x <= pat(a, pass); end
          end
          if (last) begin prt <= 1'b1; banner <= 1'b0; st <= W_REPORT; end
          else begin a <= a + 1'b1; req <= 1'b1; st <= W_READ; end
        end
        W_REPORT: if (!prt && !prt_busy) begin pass <= pass + 1'b1; a <= 0; we <= 1'b1; req <= 1'b1; st <= W_WRITE; end
        default: st <= W_READY;
      endcase
    end
  assign leds = {ready, 1'b0, st == W_READ || st == W_CMP1 || st == W_CMP2, st == W_WRITE, any_err, pass[0]};

  // the printer: the banner, or a report line of 9 fields (a label and 8 hex digits, then a space)
  reg  [3:0]  f = 0, k = 0;                     // field, character in it
  reg         busy = 1'b0, tx_go = 1'b0;
  reg  [7:0]  ch = 0;
  wire        tx_busy;
  assign prt_busy = busy;
  reg  [31:0] fv;
  reg  [7:0]  fl;
  always @(*) begin
    case (f)
      0: {fl, fv} = {"P", pass};
      1: {fl, fv} = {"2", err2};
      2: {fl, fv} = {"h", errh};
      3: {fl, fv} = {"3", err3};
      4: {fl, fv} = {"i", erri};
      5: {fl, fv} = {"4", err4};
      6: {fl, fv} = {"A", bad_a};
      7: {fl, fv} = {"G", bad_g};
      default: {fl, fv} = {"X", bad_x};
    endcase
  end
  // the field and digit, through registers (so that the path is short at 108 MHz): they settle in
  // three cycles after f or k changes, and the printer waits that long before each character
  reg  [31:0] fv_q = 0;
  reg  [7:0]  fl_q = 0;
  reg  [3:0]  nib = 0;
  reg  [1:0]  settle = 0;
  always @(posedge clk) begin fv_q <= fv; fl_q <= fl; nib <= fv_q >> (4 * (8 - k)); end   // k 1-8: digits from the top
  wire [7:0] hex = nib < 10 ? "0" + nib : "A" - 10 + nib;
  reg  [7:0] bch;
  always @(*)
    case (k)
      0: bch = "S"; 1: bch = "D"; 2: bch = "R"; 3: bch = "A"; 4: bch = "M"; 5: bch = " ";
      6: bch = "t"; 7: bch = "e"; 8: bch = "s"; 9: bch = "t"; 10: bch = 8'h0D; default: bch = 8'h0A;
    endcase
  always @(posedge clk) begin
    tx_go <= 1'b0;
    if (settle != 0) settle <= settle - 1'b1;
    if (prt) begin busy <= 1'b1; f <= 0; k <= 0; settle <= 3; end
    else if (busy && !tx_busy && !tx_go && settle == 0) begin
      settle <= 3;
      if (banner) begin
        ch <= bch; tx_go <= 1'b1;
        if (k == 11) busy <= 1'b0; else k <= k + 1'b1;
      end else if (f == 9) begin                // the line's end: CR, LF
        ch <= k == 0 ? 8'h0D : 8'h0A; tx_go <= 1'b1;
        if (k == 1) busy <= 1'b0; else k <= k + 1'b1;
      end else begin
        ch <= k == 0 ? fl_q : k == 9 ? " " : hex; tx_go <= 1'b1;
        if (k == 9) begin k <= 0; f <= f + 1'b1; end else k <= k + 1'b1;
      end
    end
  end

  // the UART transmitter: start bit, 8 data bits LSB first, stop bit
  reg  [9:0]  sh = 10'h3FF;
  reg  [3:0]  bits = 0;
  reg  [9:0]  cnt = 0;
  assign tx = sh[0];
  assign tx_busy = bits != 0;
  always @(posedge clk)
    if (tx_go && bits == 0) begin sh <= {1'b1, ch, 1'b0}; bits <= 10; cnt <= DIV - 1; end
    else if (bits != 0) begin
      if (cnt == 0) begin sh <= {1'b1, sh[9:1]}; bits <= bits - 1'b1; cnt <= DIV - 1; end
      else cnt <= cnt - 1'b1;
    end
endmodule
