// SPDX-License-Identifier: Apache-2.0
// engine.sv -- one protocol engine. ISA: docs/isa.md
//
// Timing contract: every instruction takes exactly one clock, plus its own
// post-delay field, except DELAY n (n clocks) and the three that wait on
// something else: WAIT, PULL and SYNC. Pin outputs are registered.
`default_nettype none
module engine (
  input  wire         clk,
  input  wire         rst_n,        // synchronous
  input  wire         start_i,      // pulse: pc=0, clear flags, run
  input  wire         stop_i,       // pulse: stop, pins hold
  output logic        run_o,
  output logic        timeout_o,    // last WAIT timed out
  // program memory (combinational read)
  output logic [5:0]  pc_o,
  input  wire  [15:0] instr_i,
  // TX byte stream from host
  input  wire  [7:0]  tx_data_i,
  input  wire         tx_valid_i,
  output logic        tx_ready_o,
  // capture stream to host. No ready: a full FIFO must never stall pin timing.
  output logic        cap_valid_o,
  output logic        cap_kind_o,   // 0 = received byte (PUSH), 1 = pin snapshot (CAP)
  output logic [7:0]  cap_data_o,
  // rendezvous with the other engine: both leave SYNC on the same clock
  output logic        at_sync_o,
  input  wire         sync_go_i,
  // pins, already synchronised
  input  wire  [7:0]  pin_i,
  output logic [7:0]  pin_o,
  output logic [7:0]  pin_oe_o
);
  localparam logic [2:0] OP_SET = 3'd0, OP_DIR = 3'd1, OP_WAIT = 3'd2, OP_DELAY = 3'd3,
                         OP_SHIFT = 3'd4, OP_JMP = 3'd5, OP_CAP = 3'd6, OP_SYS = 3'd7;
  localparam logic [2:0] SYS_HALT = 3'd0, SYS_PULL = 3'd1, SYS_PUSH = 3'd2,
                         SYS_LDC = 3'd3, SYS_SYNC = 3'd4, SYS_LDO = 3'd5;

  logic [12:0] dly;          // clocks still to burn before the next instruction
  logic [13:0] wait_cnt;     // clocks spent in the current WAIT
  logic [7:0]  cnt, osr, isr, pin_q;

  wire [15:0] ir   = instr_i;
  wire [2:0]  op   = ir[15:13];
  wire [2:0]  sub  = ir[12:10];
  wire        exec = run_o && (dly == '0);

  // ---- WAIT ----
  logic wait_hit;
  wire  wpin  = pin_i[ir[12:10]];
  wire  wprev = pin_q[ir[12:10]];
  always_comb
    unique case (ir[9:8])
      2'd0:    wait_hit = !wpin;
      2'd1:    wait_hit =  wpin;
      2'd2:    wait_hit = !wpin &&  wprev;
      default: wait_hit =  wpin && !wprev;
    endcase
  // timeout field counts units of 64 clocks; 0 = wait forever
  wire wait_to = (ir[7:0] != '0) && (wait_cnt == {ir[7:0], 6'd0} - 14'd1);

  // ---- JMP ----
  logic take;
  wire  jpin = pin_i[ir[9:7]];
  always_comb
    unique case (ir[12:10])
      3'd0:    take = !ir[7] || osr[7];   // always, or `obit`: next bit to shift out
      3'd1:    take = (cnt != '0);
      3'd2:    take = timeout_o;
      3'd3:    take = !tx_valid_i;
      3'd4:    take = jpin;
      3'd5:    take = !jpin;
      3'd6:    take = isr[0];
      default: take = tx_valid_i;
    endcase

  // ---- SHIFT ----
  wire sh_in   = ir[12];
  wire sh_lsb  = ir[11];
  wire sh_od   = ir[2];
  wire out_bit = sh_lsb ? osr[0] : osr[7];
  wire in_bit  = pin_i[ir[10:8]];

  wire stall = (op == OP_WAIT && !wait_hit && !wait_to) ||
               (op == OP_SYS && sub == SYS_PULL && !tx_valid_i) ||
               (op == OP_SYS && sub == SYS_SYNC && !sync_go_i);

  assign at_sync_o   = exec && op == OP_SYS && sub == SYS_SYNC;

  assign tx_ready_o  = run_o && op == OP_SYS && sub == SYS_PULL;
  assign cap_valid_o = exec && (op == OP_CAP || (op == OP_SYS && sub == SYS_PUSH));
  assign cap_kind_o  = (op == OP_CAP);
  assign cap_data_o  = (op == OP_CAP) ? pin_i : isr;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      run_o <= 1'b0;  timeout_o <= 1'b0;  pc_o <= '0;  dly <= '0;  wait_cnt <= '0;
      cnt   <= '0;    osr <= '0;  isr <= '0;  pin_q <= '0;  pin_o <= '0;  pin_oe_o <= '0;
    end else begin
      pin_q <= pin_i;
      if (stop_i) begin
        run_o <= 1'b0;
      end else if (start_i) begin
        run_o <= 1'b1;  pc_o <= '0;  dly <= '0;  wait_cnt <= '0;  timeout_o <= 1'b0;
      end else if (run_o && dly != '0) begin
        dly <= dly - 1'b1;
      end else if (exec) begin
        if (!stall) begin
          pc_o <= pc_o + 1'b1;
          if (pc_o == 6'd63) run_o <= 1'b0;   // running off the end halts, never wraps
        end
        unique case (op)
          OP_SET: begin
            pin_o[ir[12:10]] <= ir[9];
            pin_o[ir[8:6]]   <= ir[5];
            dly <= {8'd0, ir[4:0]};
          end
          OP_DIR: begin
            pin_oe_o[ir[12:10]] <= ir[9];
            pin_oe_o[ir[8:6]]   <= ir[5];
            dly <= {8'd0, ir[4:0]};
          end
          OP_WAIT: begin
            wait_cnt <= stall ? wait_cnt + 1'b1 : '0;
            if (!stall) timeout_o <= !wait_hit;
          end
          OP_DELAY: dly <= (ir[12:0] == '0) ? '0 : ir[12:0] - 1'b1;
          OP_SHIFT: begin
            if (sh_in) begin
              isr <= sh_lsb ? {in_bit, isr[7:1]} : {isr[6:0], in_bit};
            end else begin
              osr <= sh_lsb ? {1'b0, osr[7:1]} : {osr[6:0], 1'b0};
              if (sh_od) pin_oe_o[ir[10:8]] <= !out_bit;   // open drain: 0 drives, 1 releases
              else       pin_o[ir[10:8]]    <= out_bit;
            end
            if (ir[3]) pin_o[ir[7:5]] <= ir[4];            // side-set, same clock edge
            dly <= {11'd0, ir[1:0]};
          end
          OP_JMP: begin
            if (take) begin pc_o <= ir[5:0]; run_o <= 1'b1; end
            if (ir[12:10] == 3'd1 && cnt != '0) cnt <= cnt - 1'b1;
          end
          OP_SYS:
            case (sub)
              SYS_HALT: begin run_o <= 1'b0; pc_o <= pc_o; end
              SYS_PULL: if (tx_valid_i) osr <= tx_data_i;
              SYS_LDC:  cnt <= ir[7:0];
              SYS_LDO:  osr <= ir[7:0];
              default: ;      // PUSH and SYNC act through the assigns above
            endcase
          default: ;          // CAP
        endcase
      end
    end
  end
endmodule
`default_nettype wire
