// SPDX-License-Identifier: Apache-2.0
// zed_core.sv -- the chip and a complete miniNOC side by side in one FPGA, joined by the
// flit link. The link goes out of one Pmod connector and back in on another, so the
// eight wires between them are real and can be probed or pulled off. use_pins = 0 joins
// them inside the FPGA instead, for a first check without any wiring.
module zed_core
  import noc_pkg::*;
#(parameter int RETRY = 60000) (
  input  logic       clk_chip, clk_noc,
  input  logic       host_rst,                       // from the PS, asynchronous
  input  logic       host_sck, host_csn, host_mosi,
  output logic       host_miso,
  input  logic       use_pins_i,
  // chip side connector, P0..P7
  input  logic [7:0] ja_i, output logic [7:0] ja_o, ja_oe,
  // fabric side connector, same order
  input  logic [7:0] jb_i, output logic [7:0] jb_o, jb_oe,
  output logic [7:0] led
);
  localparam int ME = 3;
  // ASYNC_REG: real flip-flops placed side by side. Without it Vivado packs these into
  // shift-register LUTs, which are no use as synchronisers.
  (* ASYNC_REG = "TRUE" *) logic [2:0] rc = '0, rn = '0;
  always_ff @(posedge clk_chip) rc <= {rc[1:0], !host_rst};
  always_ff @(posedge clk_noc)  rn <= {rn[1:0], !host_rst};
  (* ASYNC_REG = "TRUE" *) logic [1:0] up; always_ff @(posedge clk_chip) up <= {up[0], use_pins_i};
  wire use_pins = up[1];

  logic [7:0] uo, po, poe, pi, far_o;
  // undriven levels: FRM idles high, everything else low
  wire [7:0] near = (po & poe) | (~poe & 8'h01);
  assign pi    = use_pins ? ja_i : {near[7], far_o[6:3], near[2:0]};
  assign ja_o  = po;
  assign ja_oe = use_pins ? poe : '0;
  assign jb_o  = far_o;
  assign jb_oe = use_pins ? 8'h78 : '0;              // the far end drives only P3..P6
  wire [7:0] far_i = use_pins ? jb_i : near;

  tt_um_jehka_protoemu u_chip (.ui_in({5'd0, host_mosi, host_csn, host_sck}), .uo_out(uo),
    .uio_in(pi), .uio_out(po), .uio_oe(poe), .ena(1'b1), .clk(clk_chip), .rst_n(rc[2]));
  assign host_miso = uo[0];

  logic [N_EP-1:0][63:0] txd, rxd; logic [N_EP-1:0] txv, txr, txs, txe, rxv, rxr, rxs, rxe;
  logic [63:0] m_txd; logic m_txv, m_txs, m_txe, m_rxr;
  logic [15:0] n_ok, n_bad, n_dup, n_resent;
  assign far_o[7] = 1'b0; assign far_o[2:0] = '0;
  flit_link #(.RETRY(RETRY)) u_link (.clk(clk_noc), .rst_n(rn[2]),
    .rx_frm_n(far_i[0]), .rx_ck(far_i[1]), .rx_d(far_i[2]), .rx_ack(far_o[3]),
    .tx_frm_n(far_o[4]), .tx_ck(far_o[5]), .tx_d(far_o[6]), .tx_ack(far_i[7]),
    .ep_tx_data(m_txd), .ep_tx_valid(m_txv), .ep_tx_sop(m_txs), .ep_tx_eop(m_txe), .ep_tx_ready(txr[ME]),
    .ep_rx_data(rxd[ME]), .ep_rx_valid(rxv[ME]), .ep_rx_sop(rxs[ME]), .ep_rx_eop(rxe[ME]), .ep_rx_ready(m_rxr),
    .n_ok, .n_bad, .n_dup, .n_resent);
  always_comb begin
    txd = '0; txv = '0; txs = '0; txe = '0; rxr = '1;
    txd[ME] = m_txd; txv[ME] = m_txv; txs[ME] = m_txs; txe[ME] = m_txe; rxr[ME] = m_rxr;
  end
  logic [31:0] s_sink, s_frame, s_rx;
  noc_top u_noc (.clk(clk_noc), .rst_n(rn[2]), .tx_data(txd), .tx_valid(txv), .tx_ready(txr), .tx_sop(txs),
    .tx_eop(txe), .rx_data(rxd), .rx_valid(rxv), .rx_ready(rxr), .rx_sop(rxs), .rx_eop(rxe),
    .stat_sink_pkts(s_sink), .stat_framing_errs(s_frame), .stat_rx_pkts(s_rx));

  // LEDs: 0 heartbeat, 1 and 2 engines running, 3 a flit crossed, 4 a frame was refused,
  // 5 far end resent, 6 fabric saw a malformed packet (must stay dark), 7 link on real pins
  logic [24:0] hb = '0; logic [21:0] s3 = '0, s4 = '0, s5 = '0; logic [15:0] q_ok, q_bad, q_re;
  always_ff @(posedge clk_noc) begin
    hb <= hb + 1'b1; q_ok <= n_ok; q_bad <= n_bad; q_re <= n_resent;
    s3 <= (q_ok  != n_ok)     ? '1 : s3 - 22'(s3 != 0);
    s4 <= (q_bad != n_bad)    ? '1 : s4 - 22'(s4 != 0);
    s5 <= (q_re  != n_resent) ? '1 : s5 - 22'(s5 != 0);
  end
  assign led = {use_pins, s_frame != 0 || s_sink != 0, s5 != 0, s4 != 0, s3 != 0, uo[3], uo[2], hb[24]};
endmodule
