// SPDX-License-Identifier: Apache-2.0
// Tiny Tapeout top: host SPI + 32x16 program store + one engine + capture path.
`default_nettype none
module tt_um_jehka_protoemu (
    input  wire [7:0] ui_in,    // [0] host SCK  [1] host CSn  [2] host MOSI
    output wire [7:0] uo_out,   // [0] host MISO [1] capture ready [2] running ...
    input  wire [7:0] uio_in,   // protocol pins P0..P7
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
  // reset: asserted and released synchronously
  logic [1:0] rst_q;
  always_ff @(posedge clk) rst_q <= {rst_q[0], rst_n};
  wire srst_n = rst_q[1];

  // two-flop synchronisers: the engine sees pins 2 clocks late, always
  logic [7:0] pin_m, pin_s;
  always_ff @(posedge clk)
    if (!srst_n) begin pin_m <= '0; pin_s <= '0; end
    else         begin pin_m <= uio_in; pin_s <= pin_m; end

  logic        start, stop, clear, prog_we, tx_push, cap_pop;
  logic [4:0]  prog_addr, pc;
  logic [15:0] prog_data;
  logic [7:0]  tx_wdata, tx_rdata, cap_data;
  logic        tx_wready, tx_valid, tx_ready, run, timeout;
  logic        cap_push, cap_kind, cap_wready, cap_valid;
  logic [32:0] cap_rdata;
  logic        cap_ovf, tx_ovf;
  wire         core_rst_n = srst_n && !clear;

  // program store: flops, written only while stopped
  logic [15:0] prog [32];
  always_ff @(posedge clk) if (prog_we && !run) prog[prog_addr] <= prog_data;

  // free-running timestamp, 20 ns per tick at 50 MHz, wraps every ~335 ms
  logic [23:0] ts;
  always_ff @(posedge clk) if (!core_rst_n) ts <= '0; else ts <= ts + 1'b1;

  always_ff @(posedge clk)
    if (!core_rst_n) begin cap_ovf <= 1'b0; tx_ovf <= 1'b0; end
    else begin
      if (cap_push && !cap_wready) cap_ovf <= 1'b1;
      if (tx_push  && !tx_wready)  tx_ovf  <= 1'b1;
    end

  wire [7:0] status = {run, timeout, cap_ovf, tx_ovf, cap_valid, tx_valid, !tx_wready, 1'b1};

  host_spi u_host (
    .clk, .rst_n(srst_n), .sck_i(ui_in[0]), .csn_i(ui_in[1]), .mosi_i(ui_in[2]),
    .miso_o(uo_out[0]), .start_o(start), .stop_o(stop), .clear_o(clear),
    .prog_we_o(prog_we), .prog_addr_o(prog_addr), .prog_data_o(prog_data),
    .tx_push_o(tx_push), .tx_data_o(tx_wdata), .status_i(status),
    .cap_valid_i(cap_valid), .cap_data_i(cap_rdata), .cap_pop_o(cap_pop));

  sync_fifo #(.WIDTH(8), .DEPTH(8)) u_txf (
    .clk, .rst_n(core_rst_n), .in_data_i(tx_wdata), .in_valid_i(tx_push), .in_ready_o(tx_wready),
    .out_data_o(tx_rdata), .out_valid_o(tx_valid), .out_ready_i(tx_ready), .count_o());

  sync_fifo #(.WIDTH(33), .DEPTH(8)) u_capf (
    .clk, .rst_n(core_rst_n), .in_data_i({cap_kind, cap_data, ts}), .in_valid_i(cap_push),
    .in_ready_o(cap_wready), .out_data_o(cap_rdata), .out_valid_o(cap_valid),
    .out_ready_i(cap_pop), .count_o());

  engine u_eng (
    .clk, .rst_n(core_rst_n), .start_i(start), .stop_i(stop), .run_o(run), .timeout_o(timeout),
    .pc_o(pc), .instr_i(prog[pc]), .tx_data_i(tx_rdata), .tx_valid_i(tx_valid), .tx_ready_o(tx_ready),
    .cap_valid_o(cap_push), .cap_kind_o(cap_kind), .cap_data_o(cap_data),
    .pin_i(pin_s), .pin_o(uio_out), .pin_oe_o(uio_oe));

  assign uo_out[7:1] = {2'b00, tx_ovf, cap_ovf, timeout, run, cap_valid};
  wire _unused = &{ena, ui_in[7:3], 1'b0};
endmodule
`default_nettype wire
