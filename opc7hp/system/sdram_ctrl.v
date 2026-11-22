// sdram_ctrl.v - SDRAM controller for the OPC7 system: one 32-bit word per access, for the Tang Nano
// 20K's in-package SDRAM (GW2AR-18: 64 Mbit as 2M x 32; 4 banks of 2048 rows of 256 columns).
//
// Interface: present addr (a word address, 21 bits), we and, for a write, wdata, and hold req high
// until ack, which is high for one cycle of clk: a write has been sent, or rdata holds the word read.
// Then req may be dropped or held for the next access. ready is high once the SDRAM is initialised.
//
// Clocks: everything is on clk (CLK_KHZ), one clock domain. The SDRAM runs at clk / RATIO (RATIO 1
// or 2): the controller's state machine advances on every RATIO'th clk edge (en), so its commands are
// held for RATIO cycles of clk, and with RATIO 2 the CPU can run at twice the SDRAM's clock. The SDRAM
// timing below is in SDRAM cycles, worked out from CLK_KHZ and RATIO, so it is right at any frequency.
//
// The SDRAM clock: its rising edge comes SCLK_PH half cycles of clk after the enabled edge on which
// the controller sets a command (default RATIO, half an SDRAM cycle: the inverted clock). With GOWIN
// defined (the Tang Nano builds) it comes from an ODDR, a DDR output register in the pin's I/O cell,
// so its phase is set by the I/O cell, not by routing that changes from build to build; its D0 is
// output while clk is high and D1 while it is low, for the cycle after the edge that loads them (with
// RATIO 1 they are constant). Otherwise (simulation) a register pair does the same.
//
// Each access is closed-page: ACTIVATE, then READ or WRITE with auto precharge (A10 high), so every
// bank is idle between accesses and refresh needs no precharge first. Read data is captured CAP_T
// cycles of clk after the READ command is registered (default 3 SDRAM cycles). With CAS latency 2 the
// SDRAM drives it tAC after its clock edge a cycle after the READ, half a cycle after clk's, plus the
// clock's and data's delays through the pins. On the Tang Nano 20K at 54 MHz (bring-up test,
// 22/11/2026) the data is valid from at most 2.5 cycles after the READ; 3 is used. For bring-up,
// rdata_e and rdata_l are the same word captured one SDRAM cycle earlier and later, and rdata_h and
// rdata_i half an SDRAM cycle earlier and later (with RATIO 1, on clk's falling edge).
//
// Timing (ns, rounded up to SDRAM cycles; the values are a little above the usual -6/-7 parts'):
// tRCD and tRP 20 (and at least 2 cycles from ACTIVATE to READ or WRITE), tRC 66, tRAS 45, tRFC 70,
// tWR 15 (at least 2 cycles), tMRD 2 cycles. Refresh every 13 us (against 64 ms / 4096 = 15.6 us).
// Initialisation: INIT_US with NOPs, PRECHARGE ALL, 8 AUTO REFRESH, LOAD MODE (CAS latency CL, burst
// length 1).
module sdram_ctrl #(parameter CLK_KHZ = 54000, RATIO = 1, CL = 2, CAP_T = 3 * RATIO, SCLK_PH = RATIO,
                    INIT_US = 200) (
  input clk, input rst_n,
  input req, input we, input [20:0] addr, input [31:0] wdata,
  output reg ack = 1'b0, output reg [31:0] rdata = 0, output reg [31:0] rdata_e = 0, output reg [31:0] rdata_l = 0,
  output reg [31:0] rdata_h = 0, output reg [31:0] rdata_i = 0,
  output ready,
  output sdram_clk, output sdram_cke, output sdram_cs_n, output sdram_ras_n, output sdram_cas_n,
  output sdram_we_n, output reg [10:0] sdram_addr = 0, output reg [1:0] sdram_ba = 0, output [3:0] sdram_dqm,
  inout [31:0] sdram_dq);

  // the SDRAM's timing in its cycles
  localparam integer P_PS = (1000000000 / CLK_KHZ) * RATIO;          // its clock period, ps
  function integer cyc(input integer ns); cyc = (ns * 1000 + P_PS - 1) / P_PS; endfunction
  function integer max2(input integer a, input integer b); max2 = a > b ? a : b; endfunction
  localparam integer T_RCD = max2(2, cyc(20)), T_RP = cyc(20), T_RC = cyc(66), T_RAS = cyc(45),
                     T_RFC = cyc(70), T_WR = max2(2, cyc(15)), T_MRD = 2,
                     CAP_C = (CAP_T + RATIO - 1) / RATIO,             // the capture, in SDRAM cycles
                     // the waits after a READ and a WRITE (the next ACTIVATE comes W + 1 cycles later):
                     // tRC and tRAS + tRP from the ACTIVATE, tRP after the precharge, the data captured
                     W_RD = max2(max2(CAP_C + 1, T_RC - T_RCD - 1), max2(T_RAS + T_RP - T_RCD - 1, T_RP)),
                     W_WR = max2(max2(T_RC - T_RCD - 1, T_RAS + T_RP - T_RCD - 1), T_WR + T_RP - 1),
                     REF_CYCLES = 13000 * 1000 / P_PS,
                     INIT_CYCLES = INIT_US * (CLK_KHZ / RATIO) / 1000;

  localparam [3:0] C_NOP = 4'b0111, C_ACT = 4'b0011, C_READ = 4'b0101, C_WRITE = 4'b0100,
                   C_PRE = 4'b0010, C_REF = 4'b0001, C_MRS = 4'b0000;
  localparam S_INIT = 0, S_PRE = 1, S_IREF = 2, S_MRS = 3, S_IDLE = 4, S_RW = 5, S_WAIT = 6, S_REF = 7;

  reg  [3:0]  cmd = C_NOP;
  reg  [2:0]  state = S_INIT, next = S_INIT;
  reg  [15:0] cnt = 0;                     // init delay, or the wait before next
  reg  [3:0]  irefs = 0;
  reg  [11:0] ref_cnt = 0;
  reg         ref_due = 1'b0, inited = 1'b0;
  reg         a_we = 1'b0;
  reg  [20:0] a_addr = 0;
  reg  [31:0] a_wdata = 0, dq_out = 0;
  reg         dq_oe = 1'b0;
  reg  [CAP_T+RATIO:0] rd_t = 0;           // bit n: a READ was registered n+1 cycles of clk ago

  // the clock enable: en is high in the last cycle of clk of each SDRAM cycle
  reg  [1:0]  tk = 0;
  wire        en = tk == RATIO - 1;
  wire [1:0]  tk_n = en ? 2'd0 : tk + 1'b1;   // tk in the next cycle
  always @(posedge clk) tk <= tk_n;

  // the SDRAM clock: half cycle h (0 to 2 RATIO - 1) after an enabled edge is high if it is one of the
  // RATIO half cycles from SCLK_PH
  function wave(input integer h); wave = ((h + 2 * RATIO - SCLK_PH) % (2 * RATIO)) < RATIO; endfunction
  wire        ck0 = wave(2 * tk_n), ck1 = wave(2 * tk_n + 1);
`ifdef GOWIN
  ODDR #(.INIT(1'b0)) sdram_clk_oddr(.D0(ck0), .D1(ck1), .TX(1'b0), .CLK(clk), .Q0(sdram_clk), .Q1());
`else
  reg         q0 = 1'b0, q1 = 1'b1;
  always @(posedge clk) {q0, q1} <= {ck0, ck1};
  assign sdram_clk = clk ? q0 : q1;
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

  // the read data captures
  generate if (RATIO == 1) begin : half_neg
    always @(negedge clk) begin             // the half-cycle captures, for bring-up
      if (rd_t[CAP_T-1]) rdata_h <= sdram_dq;
      if (rd_t[CAP_T])   rdata_i <= sdram_dq;
    end
  end else begin : half_pos
    always @(posedge clk) begin
      if (rd_t[CAP_T-2]) rdata_h <= sdram_dq;
      if (rd_t[CAP_T])   rdata_i <= sdram_dq;
    end
  end endgenerate
  always @(posedge clk) begin
    ack <= 1'b0;
    rd_t <= {rd_t[CAP_T+RATIO-1:0], en && state == S_RW && !a_we};   // (set as the READ is registered)
    if (rd_t[CAP_T-RATIO-1]) rdata_e <= sdram_dq;
    if (rd_t[CAP_T-1]) begin rdata <= sdram_dq; ack <= 1'b1; end
    if (rd_t[CAP_T+RATIO-1]) rdata_l <= sdram_dq;
    if (!rst_n) begin
      state <= S_INIT; cnt <= 0; inited <= 1'b0; ref_due <= 1'b0; irefs <= 0; ref_cnt <= 0;
      cmd <= C_NOP; dq_oe <= 1'b0;
    end else if (en) begin
      cmd <= C_NOP;
      dq_oe <= 1'b0;
      if (ref_cnt == REF_CYCLES - 1) begin ref_cnt <= 0; ref_due <= 1'b1; end else ref_cnt <= ref_cnt + 1'b1;
      case (state)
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
          cnt <= a_we ? W_WR : W_RD; next <= S_IDLE; state <= S_WAIT;
        end
        S_WAIT: if (cnt <= 1) state <= next; else cnt <= cnt - 1'b1;
        default: state <= S_IDLE;
      endcase
    end
  end
endmodule
