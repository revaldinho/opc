// sdram_test_tb.v - sdram_test_core.v with the SDRAM model (../../../system/sdram_model.v), N_WORDS
// words and a fast UART; prints what the UART sends, and the model's error count, after +passes reports
`timescale 1ns / 1ps
module sdram_test_tb;
  parameter N = 4096, DIV = 8, RATIO = 1, CAP_T = 3 * RATIO, SCLK_PH = RATIO;
  reg clk = 0, rst_n = 0;
  always #(9.259 / RATIO) clk = !clk;             // 54 MHz, or 108 with RATIO 2: the SDRAM at 54
  wire tx, sclk, cke, cs_n, ras_n, cas_n, we_n;
  wire [10:0] addr; wire [1:0] ba; wire [3:0] dqm; wire [31:0] dq; wire [5:0] leds;
  sdram_test_core #(.N_WORDS(N), .DIV(DIV), .CLK_KHZ(54000 * RATIO), .RATIO(RATIO), .CAP_T(CAP_T),
                    .SCLK_PH(SCLK_PH)) core(.clk(clk), .rst_n(rst_n), .tx(tx), .leds(leds),
    .sdram_clk(sclk), .sdram_cke(cke), .sdram_cs_n(cs_n), .sdram_ras_n(ras_n), .sdram_cas_n(cas_n),
    .sdram_we_n(we_n), .sdram_addr(addr), .sdram_ba(ba), .sdram_dqm(dqm), .sdram_dq(dq));
  sdram_model #(.T_CLK(8.0)) model(.clk(sclk), .cke(cke), .cs_n(cs_n), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n),
    .addr(addr), .ba(ba), .dqm(dqm), .dq(dq));
  integer passes = 2, lines = 0, b;
  reg [7:0] c;
  initial begin
    if (!$value$plusargs("passes=%d", passes)) passes = 2;
    repeat (10) @(posedge clk); rst_n = 1;
  end
  always begin                                    // the UART: sample each bit in its middle
    @(negedge tx);
    repeat (DIV / 2) @(posedge clk);
    for (b = 0; b < 8; b = b + 1) begin repeat (DIV) @(posedge clk); c[b] = tx; end
    repeat (DIV) @(posedge clk);
    if (c != 8'h0D) $write("%c", c);
    if (c == 8'h0A) begin
      lines = lines + 1;
      if (lines > passes) begin $display("sdram_test_tb: model errors %0d", model.errors); $finish; end
    end
  end
endmodule
