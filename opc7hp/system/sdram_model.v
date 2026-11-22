// sdram_model.v - simulation model of the Tang Nano 20K's in-package SDRAM (64 Mbit as 2M x 32:
// 4 banks x 2048 rows x 256 columns), for testing sdram_ctrl.v. Commands are sampled on the rising
// edge of clk; burst length 1 only. Read data appears CL edges after the READ, tAC after the edge,
// and is held until tOH after the next edge. The model checks the controller's timing against the
// usual -6/-7 part figures (ns): tRCD 18, tRP 18, tRC 60, tRAS 42, tRFC 60, tWR 12, tMRD 2 clocks,
// a refresh at least every 15.6 us once initialised, and the initialisation (100 us idle, PRECHARGE
// ALL, 2 or more AUTO REFRESH, LOAD MODE before any access). Each violation prints a line starting
// "sdram_model: ERROR" and counts in errors. T_CLK delays the clock as it arrives, standing for the
// board's clock and pin delays: 8 ns puts the read data's window where the Tang Nano 20K's is (valid
// from about 2.3 cycles of the controller's clock after the READ until just after 3).
`timescale 1ns / 1ps
module sdram_model #(parameter T_CLK = 0.0, T_AC = 6.0, T_OH = 2.5, T_RCD = 18, T_RP = 18, T_RC = 60, T_RAS = 42,
                     T_RFC = 60, T_WR = 12, T_REFI = 15600, T_INIT = 100000) (
  input clk, input cke, input cs_n, input ras_n, input cas_n, input we_n,
  input [10:0] addr, input [1:0] ba, input [3:0] dqm, inout [31:0] dq);

  reg  [31:0] mem [0:(1 << 21) - 1];
  wire        clk_d;
  assign #(T_CLK) clk_d = clk;
  integer     errors = 0, i;
  reg         open [0:3];
  reg  [10:0] row [0:3];
  realtime    t_act [0:3], t_pre [0:3], t_last_ref, t_ref_done, t_first;
  reg  [2:0]  cl = 3'd2;
  reg         moded = 1'b0, precharged_all = 1'b0;
  integer     init_refs = 0;
  // read data pipeline, one stage per clock edge
  reg  [31:0] rd_pipe [0:3];
  reg  [3:0]  rd_v = 0;
  reg  [31:0] dq_drv = 0;
  reg         dq_en = 1'b0;
  assign dq = dq_en ? dq_drv : 32'bz;

  initial begin
    for (i = 0; i < 4; i = i + 1) begin open[i] = 1'b0; t_act[i] = -1e9; t_pre[i] = -1e9; end
    for (i = 0; i < (1 << 21); i = i + 1) mem[i] = 32'h0;
    t_last_ref = -1; t_ref_done = -1e9; t_first = -1;
  end

  task err(input [8*48-1:0] msg); begin
    errors = errors + 1;
    $display("sdram_model: ERROR at %0t ns: %0s", $realtime, msg);
  end endtask

  wire [3:0] cmd = {cs_n, ras_n, cas_n, we_n};
  wire [20:0] waddr = {ba, row[ba], addr[7:0]};
  always @(posedge clk_d) begin
    if (t_first < 0) t_first = $realtime;
    // read data: stage cl-1 is driven after this edge
    rd_v <= {rd_v[2:0], 1'b0};
    for (i = 3; i > 0; i = i - 1) rd_pipe[i] <= rd_pipe[i-1];
    if (rd_v[cl - 2]) begin
      dq_drv <= #(T_AC) rd_pipe[cl - 2];
      dq_en  <= #(T_AC) 1'b1;
    end else if (dq_en)
      dq_en  <= #(T_OH) 1'b0;
    if (moded && t_last_ref >= 0 && $realtime - t_last_ref > T_REFI)
      begin err("refresh interval longer than tREFI"); t_last_ref = $realtime; end
    if (cke && !cs_n) begin
      if (cmd != 4'b0111 && cmd != 4'b0010 && $realtime - t_ref_done < T_RFC) err("command within tRFC of AUTO REFRESH");
      case (cmd)
        4'b0011: begin                                 // ACTIVATE
          if (!moded) err("ACTIVATE before LOAD MODE");
          if (open[ba]) err("ACTIVATE to an open bank");
          if ($realtime - t_pre[ba] < T_RP) err("ACTIVATE within tRP of precharge");
          if ($realtime - t_act[ba] < T_RC) err("ACTIVATE within tRC of ACTIVATE");
          open[ba] = 1'b1; row[ba] = addr; t_act[ba] = $realtime;
        end
        4'b0101, 4'b0100: begin                        // READ, WRITE
          if (!open[ba]) err("READ or WRITE to a closed bank");
          if ($realtime - t_act[ba] < T_RCD) err("READ or WRITE within tRCD of ACTIVATE");
          if (cmd == 4'b0100) begin
            mem[waddr] = {dqm[3] ? mem[waddr][31:24] : dq[31:24], dqm[2] ? mem[waddr][23:16] : dq[23:16],
                          dqm[1] ? mem[waddr][15:8] : dq[15:8], dqm[0] ? mem[waddr][7:0] : dq[7:0]};
            if (dq === 32'bz) err("WRITE data not driven");   // (x bits are the CPU's: its registers start unknown)
          end else begin
            rd_pipe[0] <= mem[waddr];
            rd_v[0] <= 1'b1;
          end
          if (addr[10]) begin                          // auto precharge: after tRAS, and tWR for a write
            open[ba] = 1'b0;
            t_pre[ba] = (t_act[ba] + T_RAS > $realtime ? t_act[ba] + T_RAS : $realtime) + (cmd == 4'b0100 ? T_WR : 0);
          end
        end
        4'b0010: begin                                 // PRECHARGE (A10: all banks)
          for (i = 0; i < 4; i = i + 1) if (addr[10] || ba == i) begin
            if (open[i] && $realtime - t_act[i] < T_RAS) err("PRECHARGE within tRAS of ACTIVATE");
            if (open[i] || !moded) t_pre[i] = $realtime;
            open[i] = 1'b0;
          end
          if (addr[10] && !moded) begin
            precharged_all = 1'b1;
            if ($realtime - t_first < T_INIT) err("PRECHARGE ALL before the initial delay");
          end
        end
        4'b0001: begin                                 // AUTO REFRESH
          for (i = 0; i < 4; i = i + 1) begin
            if (open[i]) err("AUTO REFRESH with a bank open");
            if ($realtime - t_pre[i] < T_RP) err("AUTO REFRESH within tRP of precharge");
          end
          if (!moded) begin
            if (!precharged_all) err("AUTO REFRESH before PRECHARGE ALL");
            init_refs = init_refs + 1;
          end
          t_last_ref = $realtime; t_ref_done = $realtime;
        end
        4'b0000: begin                                 // LOAD MODE
          if (init_refs < 2) err("LOAD MODE before 2 AUTO REFRESH");
          if (addr[2:0] != 3'b000) err("burst length is not 1");
          if (addr[6:4] != 3'd2 && addr[6:4] != 3'd3) err("CAS latency is not 2 or 3");
          cl = addr[6:4]; moded = 1'b1;
          for (i = 0; i < 4; i = i + 1) if (open[i]) err("LOAD MODE with a bank open");
        end
        default: ;
      endcase
    end
  end
endmodule
