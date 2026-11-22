// sdram_ctrl.v - SDRAM controller for the OPC7 system: one 32-bit word per access, for the Tang Nano
// 20K's in-package SDRAM (GW2AR-18: 64 Mbit as 2M x 32; 4 banks of 2048 rows of 256 columns).
//
// Interface: present addr (a word address, 21 bits), we and, for a write, wdata, and hold req high
// until ack, which is high for one cycle: a write has been sent, or rdata holds the word read. Then
// req may be dropped or held for the next access. ready is high once the SDRAM is initialised.
//
// The SDRAM runs on the inverted clock (sdram_clk = ~clk), so it samples a command half a cycle after
// the controller registers it. Each access is closed-page: ACTIVATE, then READ or WRITE with auto
// precharge (A10 high), so every bank is idle between accesses and refresh needs no precharge first.
// Read data is captured CAP cycles after the READ command is registered. With CAS latency 2 the SDRAM
// drives it tAC after its clock edge a cycle after the READ, which is half a cycle after clk's, plus
// the clock's and data's delays through the pins. On the Tang Nano 20K (bring-up test, 22/11/2026) the
// data is valid from at most 2.5 cycles after the READ, so CAP is 3. For bring-up, rdata_e and rdata_l
// are the same word captured one cycle
// earlier and one later, and rdata_h and rdata_i half a cycle earlier and later (on clk's falling edge).
// With GOWIN defined (as the Tang Nano builds do), the SDRAM clock comes from an ODDR, a DDR output
// register in the pin's I/O cell, so its phase is set by the I/O cell, not by routing that changes from
// build to build; otherwise it is ~clk.
//
// Timing in cycles of clk (54 MHz: 18.5 ns), from the parameters: tRCD and tRP 2 (18 ns), tRC 4 (60 ns),
// tRFC 6, tWR 2, tMRD 2. Refresh every REF_CYCLES (700: 13 us, against 64 ms / 4096 = 15.6 us).
// Initialisation: INIT_CYCLES with NOPs (200 us), PRECHARGE ALL, 8 AUTO REFRESH, LOAD MODE (CAS
// latency CL, burst length 1).
module sdram_ctrl #(parameter CL = 2, CAP = 3, REF_CYCLES = 700, INIT_CYCLES = 11000) (
  input clk, input rst_n,
  input req, input we, input [20:0] addr, input [31:0] wdata,
  output reg ack = 1'b0, output reg [31:0] rdata = 0, output reg [31:0] rdata_e = 0, output reg [31:0] rdata_l = 0,
  output reg [31:0] rdata_h = 0, output reg [31:0] rdata_i = 0,
  output ready,
  output sdram_clk, output sdram_cke, output sdram_cs_n, output sdram_ras_n, output sdram_cas_n,
  output sdram_we_n, output reg [10:0] sdram_addr = 0, output reg [1:0] sdram_ba = 0, output [3:0] sdram_dqm,
  inout [31:0] sdram_dq);

  localparam [3:0] C_NOP = 4'b0111, C_ACT = 4'b0011, C_READ = 4'b0101, C_WRITE = 4'b0100,
                   C_PRE = 4'b0010, C_REF = 4'b0001, C_MRS = 4'b0000;
  localparam T_RCD = 2, T_RFC = 6, T_MRD = 2, T_RP = 2;
  localparam S_INIT = 0, S_PRE = 1, S_IREF = 2, S_MRS = 3, S_IDLE = 4, S_RW = 5, S_WAIT = 6, S_REF = 7;

  reg  [3:0]  cmd = C_NOP;
  reg  [2:0]  state = S_INIT, next = S_INIT;
  reg  [13:0] cnt = 0;                     // init delay, or the wait before next
  reg  [3:0]  irefs = 0;
  reg  [9:0]  ref_cnt = 0;
  reg         ref_due = 1'b0, inited = 1'b0;
  reg         a_we = 1'b0;
  reg  [20:0] a_addr = 0;
  reg  [31:0] a_wdata = 0, dq_out = 0;
  reg         dq_oe = 1'b0;
  reg  [CAP:0] rd_sh = 0;                  // bit n: a READ was registered n+1 cycles ago

`ifdef GOWIN
  ODDR #(.INIT(1'b0)) sdram_clk_oddr(.D0(1'b0), .D1(1'b1), .TX(1'b0), .CLK(clk), .Q0(sdram_clk), .Q1());
`else
  assign sdram_clk = ~clk;
`endif
  assign sdram_cke = 1'b1;
  assign {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} = cmd;
  assign sdram_dqm = 4'b0000;
  assign sdram_dq = dq_oe ? dq_out : 32'bz;
  assign ready = inited && state == S_IDLE;

  // the word address as bank, row and column: consecutive words share a row
  wire [1:0]  a_bank = a_addr[20:19];
  wire [10:0] a_row = a_addr[18:8];
  wire [7:0]  a_col = a_addr[7:0];

  always @(negedge clk) begin               // the half-cycle captures, for bring-up
    if (rd_sh[CAP-1]) rdata_h <= sdram_dq;
    if (rd_sh[CAP])   rdata_i <= sdram_dq;
  end
  always @(posedge clk) begin
    cmd <= C_NOP;
    dq_oe <= 1'b0;
    ack <= 1'b0;
    rd_sh <= {rd_sh[CAP-1:0], state == S_RW && !a_we};   // (set as the READ is registered)
    if (rd_sh[CAP-2]) rdata_e <= sdram_dq;
    if (rd_sh[CAP-1]) begin rdata <= sdram_dq; ack <= 1'b1; end
    if (rd_sh[CAP])   rdata_l <= sdram_dq;
    if (ref_cnt == REF_CYCLES - 1) begin ref_cnt <= 0; ref_due <= 1'b1; end else ref_cnt <= ref_cnt + 1'b1;
    if (!rst_n) begin
      state <= S_INIT; cnt <= 0; inited <= 1'b0; ref_due <= 1'b0; irefs <= 0;
    end else case (state)
      S_INIT: if (cnt == INIT_CYCLES) state <= S_PRE; else cnt <= cnt + 1'b1;
      S_PRE: begin                       // PRECHARGE ALL
        cmd <= C_PRE; sdram_addr <= 11'h400;
        cnt <= T_RP; next <= S_IREF; irefs <= 0; state <= S_WAIT;
      end
      S_IREF: begin                      // 8 AUTO REFRESH
        cmd <= C_REF; irefs <= irefs + 1'b1;
        cnt <= T_RFC; next <= irefs == 7 ? S_MRS : S_IREF; state <= S_WAIT;
      end
      S_MRS: begin                       // LOAD MODE: CAS latency CL, burst length 1, sequential
        cmd <= C_MRS; sdram_ba <= 2'b00; sdram_addr <= {4'b0000, CL[2:0], 4'b0000};
        cnt <= T_MRD; next <= S_IDLE; state <= S_WAIT; inited <= 1'b1;
      end
      S_IDLE:
        if (ref_due) begin
          cmd <= C_REF; ref_due <= 1'b0;
          cnt <= T_RFC; next <= S_IDLE; state <= S_WAIT;
        end else if (req && !ack) begin  // (the cycle of an ack, req is still the last access's)
          a_we <= we; a_addr <= addr; a_wdata <= wdata;
          cmd <= C_ACT; sdram_ba <= addr[20:19]; sdram_addr <= addr[18:8];
          cnt <= T_RCD - 1; next <= S_RW; state <= S_WAIT;
        end
      S_RW: begin                        // READ or WRITE with auto precharge
        cmd <= a_we ? C_WRITE : C_READ;
        sdram_addr <= {3'b100, a_col};
        if (a_we) begin dq_out <= a_wdata; dq_oe <= 1'b1; ack <= 1'b1; end
        // then wait for the data (read) or tWR, the precharge and tRC before the next ACTIVATE
        cnt <= a_we ? 4 : CAP + 1; next <= S_IDLE; state <= S_WAIT;
      end
      S_WAIT: if (cnt <= 1) state <= next; else cnt <= cnt - 1'b1;
      default: state <= S_IDLE;
    endcase
  end
endmodule
