// SPDX-License-Identifier: Apache-2.0
// channel.sv -- one engine with its own program store, TX FIFO and capture FIFO.
`default_nettype none
module channel (
  input  wire         clk,
  input  wire         rst_n,       // synchronous; clears everything but the program
  input  wire         start_i, stop_i,
  input  wire         prog_we_i,
  input  wire  [5:0]  prog_addr_i,
  input  wire  [15:0] prog_data_i,
  input  wire         tx_push_i,
  input  wire  [7:0]  tx_data_i,
  output logic        cap_valid_o,
  output logic [32:0] cap_data_o,  // {kind, data, timestamp}
  input  wire         cap_pop_i,
  output logic [7:0]  status_o,
  input  wire  [23:0] ts_i,
  output logic        at_sync_o,
  input  wire         sync_go_i,
  input  wire  [7:0]  pin_i,
  output logic [7:0]  pin_o,
  output logic [7:0]  pin_oe_o
);
  logic        run, timeout, tx_wready, tx_valid, tx_ready;
  logic        cap_push, cap_kind, cap_wready, cap_ovf, tx_ovf;
  logic [7:0]  tx_rdata, cap_byte;
  logic [5:0]  pc;

  // flops, written only while the engine is stopped
  logic [15:0] prog [64];
  always_ff @(posedge clk) if (prog_we_i && !run) prog[prog_addr_i] <= prog_data_i;

  always_ff @(posedge clk)
    if (!rst_n) begin cap_ovf <= 1'b0; tx_ovf <= 1'b0; end
    else begin
      if (cap_push  && !cap_wready) cap_ovf <= 1'b1;
      if (tx_push_i && !tx_wready)  tx_ovf  <= 1'b1;
    end

  assign status_o = {run, timeout, cap_ovf, tx_ovf, cap_valid_o, tx_valid, !tx_wready, 1'b1};

  sync_fifo #(.WIDTH(8), .DEPTH(16)) u_txf (
    .clk, .rst_n, .in_data_i(tx_data_i), .in_valid_i(tx_push_i), .in_ready_o(tx_wready),
    .out_data_o(tx_rdata), .out_valid_o(tx_valid), .out_ready_i(tx_ready), .count_o());

  sync_fifo #(.WIDTH(33), .DEPTH(16)) u_capf (
    .clk, .rst_n, .in_data_i({cap_kind, cap_byte, ts_i}), .in_valid_i(cap_push),
    .in_ready_o(cap_wready), .out_data_o(cap_data_o), .out_valid_o(cap_valid_o),
    .out_ready_i(cap_pop_i), .count_o());

  engine u_eng (
    .clk, .rst_n, .start_i, .stop_i, .run_o(run), .timeout_o(timeout),
    .pc_o(pc), .instr_i(prog[pc]), .tx_data_i(tx_rdata), .tx_valid_i(tx_valid),
    .tx_ready_o(tx_ready), .cap_valid_o(cap_push), .cap_kind_o(cap_kind), .cap_data_o(cap_byte),
    .at_sync_o, .sync_go_i, .pin_i, .pin_o, .pin_oe_o);
endmodule
`default_nettype wire
