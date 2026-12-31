// SPDX-License-Identifier: Apache-2.0
// Tiny Tapeout top: host SPI, two engines, one timestamp, eight shared pins.
`default_nettype none
module tt_um_jehka_protoemu (
    input  wire [7:0] ui_in,    // [0] host SCK  [1] host CSn  [2] host MOSI
    output wire [7:0] uo_out,   // [0] host MISO, then status: see info.yaml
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

  logic        clear, prog_we;
  logic [1:0]  start, stop, tx_push, cap_valid, cap_pop, at_sync;
  logic [6:0]  prog_addr;             // [6] selects the engine
  logic [15:0] prog_data;
  logic [7:0]  tx_wdata;
  logic [7:0]  status [2], eo [2], eoe [2];
  logic [32:0] cap [2];
  wire         core_rst_n = srst_n && !clear;

  // Two-flop input synchronisers, and one output register. The register keeps the
  // merge logic below from glitching the pins. All pins are delayed equally.
  logic [7:0] pin_m, pin_s, out_q, oe_q;
  always_ff @(posedge clk)
    if (!core_rst_n) begin pin_m <= '0; pin_s <= '0; out_q <= '0; oe_q <= '0; end
    else begin
      pin_m <= uio_in;
      pin_s <= pin_m;
      // wired-AND: if both engines drive a pin, 0 wins, as on an open-drain bus
      out_q <= (eo[0] | ~eoe[0]) & (eo[1] | ~eoe[1]);
      oe_q  <= eoe[0] | eoe[1];
    end
  assign uio_out = out_q;
  assign uio_oe  = oe_q;

  // free-running timestamp shared by both engines, so their records compare
  logic [23:0] ts;
  always_ff @(posedge clk) if (!core_rst_n) ts <= '0; else ts <= ts + 1'b1;

  host_spi u_host (
    .clk, .rst_n(srst_n), .sck_i(ui_in[0]), .csn_i(ui_in[1]), .mosi_i(ui_in[2]),
    .miso_o(uo_out[0]), .start_o(start), .stop_o(stop), .clear_o(clear),
    .prog_we_o(prog_we), .prog_addr_o(prog_addr), .prog_data_o(prog_data),
    .tx_push_o(tx_push), .tx_data_o(tx_wdata), .status_a_i(status[0]), .status_b_i(status[1]),
    .cap_valid_i(cap_valid), .cap_a_i(cap[0]), .cap_b_i(cap[1]), .cap_pop_o(cap_pop));

  for (genvar i = 0; i < 2; i++) begin : g_ch
    // SYNC passes when the partner is also at SYNC, or is not running at all
    wire go = at_sync[1-i] || !status[1-i][7];
    channel u_ch (
      .clk, .rst_n(core_rst_n), .start_i(start[i]), .stop_i(stop[i]),
      .prog_we_i(prog_we && prog_addr[6] == 1'(i)), .prog_addr_i(prog_addr[5:0]),
      .prog_data_i(prog_data), .tx_push_i(tx_push[i]), .tx_data_i(tx_wdata),
      .cap_valid_o(cap_valid[i]), .cap_data_o(cap[i]), .cap_pop_i(cap_pop[i]),
      .status_o(status[i]), .ts_i(ts), .at_sync_o(at_sync[i]), .sync_go_i(go),
      .pin_i(pin_s), .pin_o(eo[i]), .pin_oe_o(eoe[i]));
  end

  assign uo_out[1] = |cap_valid;
  assign uo_out[2] = status[0][7];                        // A running
  assign uo_out[3] = status[1][7];                        // B running
  assign uo_out[4] = status[0][6] | status[1][6];         // a WAIT timed out
  assign uo_out[5] = |{status[0][5:4], status[1][5:4]};   // a FIFO overflowed
  assign uo_out[7:6] = 2'b00;
  wire _unused = &{ena, ui_in[7:3], 1'b0};
endmodule
`default_nettype wire
