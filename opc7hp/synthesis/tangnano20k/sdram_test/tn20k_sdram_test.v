// tn20k_sdram_test.v - the SDRAM bring-up test (sdram_test_core.v) on the Tang Nano 20K: 54 MHz from the
// PLL (../tn20k_pll.v), the report on the USB serial bridge's UART at 115200 baud, S1 restarts the
// test. The in-package SDRAM's pins are the GW2AR-18's internal ones, known to the tools by these port
// names (O_sdram_*, IO_sdram_dq), so they need no constraints. LEDs (active low): 0 pass parity, 1 an
// error, 2 writing, 3 reading, 5 SDRAM ready.
module tn20k_sdram_test(input clk27, input btn, output uart_tx, output [5:0] led,
  output O_sdram_clk, output O_sdram_cke, output O_sdram_cs_n, output O_sdram_cas_n, output O_sdram_ras_n,
  output O_sdram_wen_n, output [3:0] O_sdram_dqm, output [10:0] O_sdram_addr, output [1:0] O_sdram_ba,
  inout [31:0] IO_sdram_dq);
  wire clk, locked;
  tn20k_pll pll(.clock_in(clk27), .clock_out(clk), .locked(locked));
  reg [7:0] por = 8'h0;
  reg [1:0] btn_s = 2'b0;
  reg btn_idle = 1'b0;
  wire pressed = btn_s[1] != btn_idle;
  wire rst_n = &por;
  always @(posedge clk) begin
    btn_s <= {btn_s[0], btn};
    if (!rst_n) btn_idle <= btn_s[1];
    if (!locked || (rst_n && pressed)) por <= 8'h0; else if (!rst_n) por <= por + 8'h1;
  end
  wire [5:0] leds;
  sdram_test_core core(.clk(clk), .rst_n(rst_n), .tx(uart_tx), .leds(leds),
    .sdram_clk(O_sdram_clk), .sdram_cke(O_sdram_cke), .sdram_cs_n(O_sdram_cs_n), .sdram_ras_n(O_sdram_ras_n),
    .sdram_cas_n(O_sdram_cas_n), .sdram_we_n(O_sdram_wen_n), .sdram_addr(O_sdram_addr), .sdram_ba(O_sdram_ba),
    .sdram_dqm(O_sdram_dqm), .sdram_dq(IO_sdram_dq));
  assign led = ~leds;
endmodule
