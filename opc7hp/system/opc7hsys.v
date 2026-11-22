// opc7hsys.v - OPC7 system: opc7hpcpu with a boot ROM, main memory in block RAM or SDRAM (no caches
// yet), and I/O. Board independent; a board top adds the clock, reset and pins.
//
// Memory (word addresses, both CPU ports):
//   0x00000-0x00FFF  boot ROM, 4K words, two read ports (instruction and data): ROM_FILE
//   0x01000-0xFFFFF  RAM. With SDRAM 0: block RAM, 2**RAM_AW words repeated through the space, loaded
//                    from RAM_FILE. With SDRAM 1 (added 22/11/2026): the SDRAM, through sdram_ctrl.v,
//                    all of it (the low 1M words of a 2M word part). The RAM words under the ROM are
//                    not reachable. Writes to the ROM are ignored.
// I/O (IN/OUT, qualified by vio; addresses with bits 15-8 zero, others read 0, writes ignored):
//   0x00-0x01  UART: 0 status (read: bit 0 TX room, bit 1 RX data; write: empty the FIFOs), 1 data
//   0x10-0x12  GPIO: 0x10 input pins (read), 0x11 output register, 0x12 direction (1 = drive)
//   0x20-0x21  CPC-CPLINK (not yet: reads 0)
//   0x30       cache control (no caches yet: writes ignored, reads 0)
// The ROM, the block RAM and I/O answer in one cycle. An SDRAM access holds its port's wait input
// (iwait, dwait) high until the word is read or written (about 7 SDRAM cycles); the two ports share the SDRAM,
// the data port first if both are waiting. Each port takes a request only when its wait is low, and
// keeps its reply (and where it came from) until it takes the next, as opc7hpcpu.v needs.
// A halt instruction stops the CPU until reset (halted); I/O and memory writes are blocked from then on.
// Reset is rst_n, or a break on the UART's RX line: held low for BRK_BITS bit times (a character is at
// most 9 low bits), it resets the system until the line goes high again (added 22/11/2026). With the
// boot loader in the ROM (opc7sys_loader.s), a host gets back to the loader that way, whatever the
// program is doing. A break does not reset the SDRAM controller (only rst_n does), so the SDRAM keeps
// being refreshed and keeps its contents.
// Clocks: one clock, clk (CLK_KHZ). The SDRAM runs at clk / SDRAM_RATIO (1 or 2), on a clock enable
// in the controller, so with 2 the CPU can run at twice the SDRAM's clock (added 23/11/2026).
// SDRAM_CAP_T is the read capture in cycles of clk (sdram_ctrl.v's CAP_T): it depends on the SDRAM's
// clock, as measured on the board (the Tang Nano 20K: 3 SDRAM cycles at 54 MHz, 2.5 at 40.5).
module opc7hsys #(parameter RAM_AW = 14, ROM_FILE = "rom.hex", RAM_FILE = "ram.hex", UART_DIV = 469,
                  BRK_BITS = 20, SDRAM = 0, CLK_KHZ = 54000, SDRAM_RATIO = 1, SDRAM_CAP_T = 3 * SDRAM_RATIO,
                  SDRAM_INIT_US = 200) (
  input clk, input rst_n,
  input uart_rx, output uart_tx,
  input [31:0] gpio_in, output [31:0] gpio_out, output [31:0] gpio_oe,
  output halted,
  output sdram_clk, output sdram_cke, output sdram_cs_n, output sdram_ras_n, output sdram_cas_n,
  output sdram_we_n, output [10:0] sdram_addr, output [1:0] sdram_ba, output [3:0] sdram_dqm,
  inout [31:0] sdram_dq);
  wire [31:0] din, dout, idin;
  wire [19:0] address, iaddr;
  wire        rnw, vda, vio, ird, hlt, iwait, dwait;
  reg         halted_q = 1'b0;
  assign halted = halted_q;

  // a break on the RX line resets the system: rst_i_n is the reset used everywhere below
  localparam  BRK_CYCLES = BRK_BITS * UART_DIV, BW = $clog2(BRK_CYCLES + 1);
  reg  [1:0]    rx_s = 2'b11;
  reg  [BW-1:0] brk_cnt = 0;
  reg           brk = 1'b0;
  always @(posedge clk) begin
    rx_s <= {rx_s[0], uart_rx};
    if (rx_s[1]) {brk_cnt, brk} <= 0;
    else if (brk_cnt == BRK_CYCLES) brk <= 1'b1;
    else brk_cnt <= brk_cnt + 1'b1;
  end
  wire        rst_i_n = rst_n && !brk;

  always @(posedge clk)
    if (!rst_i_n) halted_q <= 1'b0; else if (hlt) halted_q <= 1'b1;

  opc7hpcpu cpu(.idin(idin), .din(din), .clk(clk), .reset_b(rst_i_n), .int_b(2'b11), .clken(!halted_q),
                .iwait(iwait), .dwait(dwait), .vda(vda), .vio(vio), .dout(dout), .address(address), .rnw(rnw),
                .iaddr(iaddr), .ird(ird), .hlt(hlt));

  // requests taken at this clock edge, and where they go
  wire        i_take = ird && !iwait && !halted_q;
  wire        d_take = (vda || vio) && !dwait && !halted_q;
  wire        d_rom = address[19:12] == 8'h0, i_rom = iaddr[19:12] == 8'h0;
  localparam  SRC_RAM = 2'd0, SRC_ROM = 2'd1, SRC_IO = 2'd2;
  reg  [1:0]  d_src = SRC_ROM;
  reg         i_src_rom = 1'b1;
  always @(posedge clk) begin
    if (i_take) i_src_rom <= i_rom;
    if (d_take) d_src <= vio ? SRC_IO : d_rom ? SRC_ROM : SRC_RAM;
  end

  // the boot ROM
  reg  [31:0] rom [0:4095];
  initial $readmemh(ROM_FILE, rom);
  reg  [31:0] rom_d = 0, rom_i = 0;
  always @(posedge clk) if (d_take) rom_d <= rom[address[11:0]];
  always @(posedge clk) if (i_take) rom_i <= rom[iaddr[11:0]];

  // the RAM
  wire [31:0] ram_rd, ram_ri;                 // the RAM's replies to the data and instruction ports
  generate if (SDRAM) begin : sdram_ram
    // each port: a RAM request taken makes it pending (its wait high) until the SDRAM has done it
    reg         i_pend = 1'b0, d_pend = 1'b0, d_we = 1'b0;
    reg  [19:0] i_a = 0, d_a = 0;
    reg  [31:0] d_wd = 0, i_rep = 0, d_rep = 0;
    reg  [1:0]  g = 0;                          // the port with the SDRAM: 0 none, 1 instruction, 2 data
    wire        ack, ready;
    wire [31:0] rdata;
    sdram_ctrl #(.CLK_KHZ(CLK_KHZ), .RATIO(SDRAM_RATIO), .CAP_T(SDRAM_CAP_T), .INIT_US(SDRAM_INIT_US)) ctrl(.clk(clk), .rst_n(rst_n), .req(g != 0), .we(g == 2 && d_we),
      .addr({1'b0, g == 2 ? d_a : i_a}), .wdata(d_wd), .ack(ack), .rdata(rdata), .rdata_e(), .rdata_l(),
      .rdata_h(), .rdata_i(), .ready(ready),
      .sdram_clk(sdram_clk), .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n),
      .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_addr(sdram_addr), .sdram_ba(sdram_ba),
      .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq));
    always @(posedge clk)
      if (!rst_i_n) {i_pend, d_pend, g} <= 0;
      else begin
        if (i_take && !i_rom) begin i_pend <= 1'b1; i_a <= iaddr; end
        if (d_take && vda && !d_rom) begin d_pend <= 1'b1; d_a <= address; d_we <= !rnw; d_wd <= dout; end
        if (g == 0 && ready) begin
          if (d_pend) g <= 2; else if (i_pend) g <= 1;
        end else if (ack) begin
          if (g == 1) begin i_rep <= rdata; i_pend <= 1'b0; end
          if (g == 2) begin d_rep <= rdata; d_pend <= 1'b0; end
          g <= 0;
        end
      end
    assign {iwait, dwait} = {i_pend, d_pend};
    assign {ram_ri, ram_rd} = {i_rep, d_rep};
  end else begin : bram_ram
    // no_rw_check: the CPU never uses din in a write cycle (see top_opc7hp.v)
    (* no_rw_check *) reg [31:0] ram [0:(1 << RAM_AW) - 1];
    reg  [31:0] ram_d = 0, ram_i = 0;
    integer i;
    initial begin
`ifndef SYNTHESIS
      for (i = 0; i < (1 << RAM_AW); i = i + 1) ram[i] = 32'h0;   // as block RAM starts (and the emulators)
`endif
      $readmemh(RAM_FILE, ram);
    end
    always @(posedge clk)
      if (d_take && vda) begin
        if (!rnw && !d_rom) ram[address[RAM_AW-1:0]] <= dout;
        ram_d <= ram[address[RAM_AW-1:0]];
      end
    always @(posedge clk) if (i_take) ram_i <= ram[iaddr[RAM_AW-1:0]];
    assign {iwait, dwait} = 2'b00;
    assign {ram_ri, ram_rd} = {ram_i, ram_d};
    assign {sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = 6'b011111;
    assign {sdram_addr, sdram_ba, sdram_dqm} = {11'h0, 2'b0, 4'hF};
    assign sdram_dq = 32'bz;
  end endgenerate

  // I/O
  wire        io    = d_take && vio && address[15:8] == 8'h0;
  wire        io_rd = io && rnw, io_wr = io && !rnw;
  wire [3:0]  dev   = address[7:4];
  wire [31:0] uart_rdata;
  opc7_uart #(.DIV(UART_DIV)) uart(.clk(clk), .rst(!rst_i_n), .rd(io_rd && dev == 4'h0), .wr(io_wr && dev == 4'h0),
                                   .a(address[0]), .wdata(dout[7:0]), .rdata(uart_rdata), .rx(uart_rx), .tx(uart_tx));
  reg  [31:0] gpio_o = 0, gpio_d = 0, gpio_s0 = 0, gpio_s1 = 0;
  assign {gpio_out, gpio_oe} = {gpio_o, gpio_d};
  always @(posedge clk) begin
    {gpio_s1, gpio_s0} <= {gpio_s0, gpio_in};    // synchroniser
    if (!rst_i_n) {gpio_o, gpio_d} <= 0;
    else if (io_wr && dev == 4'h1) begin
      if (address[1:0] == 2'd1) gpio_o <= dout;
      if (address[1:0] == 2'd2) gpio_d <= dout;
    end
  end
  wire [31:0] gpio_rdata = address[1:0] == 2'd0 ? gpio_s1 : address[1:0] == 2'd1 ? gpio_o :
                           address[1:0] == 2'd2 ? gpio_d : 32'h0;
  wire [31:0] io_rdata = dev == 4'h0 ? uart_rdata : dev == 4'h1 ? gpio_rdata : 32'h0;
  reg  [31:0] io_q = 0;
  always @(posedge clk)
    if (d_take && vio) io_q <= io_rd ? io_rdata : 32'h0;   // 0 outside the decoded range

  // the replies, from where each port's last request went
  assign din  = d_src == SRC_IO ? io_q : d_src == SRC_ROM ? rom_d : ram_rd;
  assign idin = i_src_rom ? rom_i : ram_ri;
endmodule
