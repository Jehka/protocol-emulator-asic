// SPDX-License-Identifier: Apache-2.0
// Formal harness for engine.sv. Every input is unconstrained on every clock, the
// instruction word included, so the proofs hold for every program and every input.
//
//  T1  Timing contract (docs/isa.md): the engine finishes an instruction exactly when an
//      independent model says so. No instruction is ever early or late.
//  P1  Pins change only through set, dir, out or a side-set, and only the pins named.
//  P2  A stopped engine never moves a pin, reads the TX FIFO or writes a capture.
//  F1  pull takes exactly one byte. Nothing else reads the TX FIFO.
//  C1  push and cap write exactly one record. Nothing else does.
//  S1  Leaving SYNC requires the go signal.
module fv_engine (
  input logic clk, input logic start, input logic stop, input logic [15:0] instr,
  input logic [7:0] txd, input logic txv, input logic go, input logic [7:0] pin);
  logic rst_n = 1'b0;
  always_ff @(posedge clk) rst_n <= 1'b1;
  logic run, tmo, txr, capv, capk, at_sync;
  logic [5:0] pc; logic [7:0] capd, po, poe;
  engine dut (.clk(clk), .rst_n(rst_n), .start_i(start), .stop_i(stop), .run_o(run), .timeout_o(tmo),
    .pc_o(pc), .instr_i(instr), .tx_data_i(txd), .tx_valid_i(txv), .tx_ready_o(txr),
    .cap_valid_o(capv), .cap_kind_o(capk), .cap_data_o(capd), .at_sync_o(at_sync), .sync_go_i(go),
    .pin_i(pin), .pin_o(po), .pin_oe_o(poe));

  // ---- independent decode, written from docs/isa.md ----
  wire i_set   = instr[15:13] == 0, i_dir = instr[15:13] == 1, i_wait = instr[15:13] == 2;
  wire i_delay = instr[15:13] == 3, i_shift = instr[15:13] == 4, i_cap = instr[15:13] == 6;
  wire i_sys   = instr[15:13] == 7;
  wire i_pull  = i_sys && instr[12:10] == 1, i_push = i_sys && instr[12:10] == 2;
  wire i_sync  = i_sys && instr[12:10] == 4;
  // clocks an instruction occupies once nothing blocks it
  logic [12:0] cost;
  always_comb begin
    cost = 13'd1;
    if (i_set || i_dir) cost = 13'd1 + instr[4:0];
    if (i_shift)        cost = 13'd1 + instr[1:0];
    if (i_delay && instr[12:0] != 0) cost = instr[12:0];
  end

  // ---- timing model: `left` clocks remain before the next instruction may act ----
  logic [12:0] left = '0;
  logic [7:0] pin_q = '0; logic [13:0] waited = '0;
  wire [7:0] sel = 8'd1 << instr[12:10];
  wire now_hi = |(pin & sel), was_hi = |(pin_q & sel);
  wire hit = instr[9:8] == 0 ? !now_hi : instr[9:8] == 1 ? now_hi :
             instr[9:8] == 2 ? (was_hi && !now_hi) : (!was_hi && now_hi);
  wire expired = instr[7:0] != 0 && waited + 14'd1 == {instr[7:0], 6'd0};
  wire blocked = (i_wait && !hit && !expired) || (i_pull && !txv) || (i_sync && !go);
  wire act  = run && left == 0;           // an instruction acts on this clock
  wire done = act && !blocked;
  always_ff @(posedge clk)
    if (!rst_n) begin left <= '0; pin_q <= '0; waited <= '0; end
    else begin
      pin_q <= pin;
      if (!stop) begin
        if (start) begin left <= '0; waited <= '0; end
        else if (run && left != 0) left <= left - 13'd1;
        else if (act) begin
          left   <= blocked ? 13'd0 : cost - 13'd1;
          if (i_wait) waited <= blocked ? waited + 14'd1 : 14'd0;
        end
      end
    end

  // which pins may change
  logic [7:0] may_o, may_oe;
  always_comb begin
    may_o = '0; may_oe = '0;
    if (i_set) may_o  = (8'd1 << instr[12:10]) | (8'd1 << instr[8:6]);
    if (i_dir) may_oe = (8'd1 << instr[12:10]) | (8'd1 << instr[8:6]);
    if (i_shift) begin
      if (!instr[12] &&  instr[2]) may_oe = 8'd1 << instr[10:8];
      if (!instr[12] && !instr[2]) may_o  = 8'd1 << instr[10:8];
      if (instr[3]) may_o = may_o | (8'd1 << instr[7:5]);
    end
  end

  logic past = 1'b0, p_live = 1'b0; logic [7:0] po_q, poe_q, mo_q, moe_q;
  always_ff @(posedge clk) begin
    past <= rst_n; po_q <= po; poe_q <= poe; mo_q <= may_o; moe_q <= may_oe;
    p_live <= act && !stop && !start;
  end

  // run.sh ties these to registers inside the engine
  (* keep *) wire [12:0] d_dly; (* keep *) wire [13:0] d_wait; (* keep *) wire [7:0] d_pinq;
  (* keep *) wire d_exec; (* keep *) wire d_stall;

  always_comb if (rst_n) begin
    T1a: assert (d_exec == act);
    T1b: assert (!act || d_stall == blocked);
    T1c: assert (d_dly == left);                       // makes T1 inductive
    T1d: assert (d_wait == waited && d_pinq == pin_q); // same
    P2:  assert (run || (!txr && !capv && !at_sync));
    F1:  assert ((txr && txv) == (done && i_pull));
    C1:  assert (capv == (act && (i_cap || i_push)));
    C2:  assert (!capv || capk == i_cap);
    C3:  assert (!(capv && capk) || capd == pin);
    S1:  assert (!(at_sync && !go) || blocked);
    if (past) begin
      P1a: assert (((po  ^ po_q)  & ~(p_live ? mo_q  : 8'd0)) == 0);
      P1b: assert (((poe ^ poe_q) & ~(p_live ? moe_q : 8'd0)) == 0);
    end
  end
  always_ff @(posedge clk) begin
    V1: cover (rst_n && done && i_shift && instr[3]);
    V2: cover (rst_n && tmo);
  end
endmodule
