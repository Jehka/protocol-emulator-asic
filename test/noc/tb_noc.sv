// SPDX-License-Identifier: Apache-2.0
// The chip wired to a complete miniNOC as endpoint 3. Two unrelated clocks: the
// chip at 50 MHz, the fabric at 70 MHz, the speed it runs at on the ZedBoard.
`timescale 1ns / 1ps
module tb_noc #(parameter bit CHECK = 1) ();
  import noc_pkg::*;
  localparam int ME = 3;
  reg clk, rst_n, ena; reg [7:0] ui_in, uio_in;
  wire [7:0] uo_out, uio_out, uio_oe;
  initial uio_in = 8'hFF;               // unused here; the shared host code sets it
  reg nclk, nrst_n;
  reg cut = 1'b0, cut_ack = 1'b0;         // test hooks: corrupt data, lose ACK
  logic [N_EP-1:0][63:0] txd, rxd; logic [N_EP-1:0] txv, txr, txs, txe, rxv, rxr, rxs, rxe;
  // one other endpoint for the test to use
  reg [63:0] p_txd; reg p_txv = 0, p_txs = 0, p_txe = 0, p_rxr = 1; wire p_txr, p_rxv, p_rxs, p_rxe;
  wire [63:0] p_rxd; localparam int PEER = 5;
  wire ack, l_frm, l_ck, l_d; wire [7:0] pad;
  assign pad[2:0] = (uio_out[2:0] | ~uio_oe[2:0]);
  assign pad[7]   = uio_out[7] | ~uio_oe[7];
  assign pad[6:3] = {l_d & ~cut, l_ck, l_frm, ack & ~cut_ack};

  wire c_frm = pad[0];                     // named so a test can wait on it
  tt_um_jehka_protoemu user_project (.ui_in, .uo_out, .uio_in(pad), .uio_out, .uio_oe, .ena, .clk, .rst_n);
  logic [15:0] n_ok, n_bad, n_dup, n_resent;
  logic [63:0] m_txd; logic m_txv, m_txs, m_txe, m_rxr;
  flit_link #(.CHECK(CHECK)) u_link (.clk(nclk), .rst_n(nrst_n), .rx_frm_n(pad[0]), .rx_ck(pad[1]), .rx_d(pad[2]),
    .rx_ack(ack), .tx_frm_n(l_frm), .tx_ck(l_ck), .tx_d(l_d), .tx_ack(pad[7]),
    .ep_tx_data(m_txd), .ep_tx_valid(m_txv), .ep_tx_sop(m_txs), .ep_tx_eop(m_txe), .ep_tx_ready(txr[ME]),
    .ep_rx_data(rxd[ME]), .ep_rx_valid(rxv[ME]), .ep_rx_sop(rxs[ME]), .ep_rx_eop(rxe[ME]), .ep_rx_ready(m_rxr),
    .n_ok, .n_bad, .n_dup, .n_resent);
  always_comb begin
    txd = '0; txv = '0; txs = '0; txe = '0; rxr = '1;
    txd[ME] = m_txd; txv[ME] = m_txv; txs[ME] = m_txs; txe[ME] = m_txe; rxr[ME] = m_rxr;
    txd[PEER] = p_txd; txv[PEER] = p_txv; txs[PEER] = p_txs; txe[PEER] = p_txe; rxr[PEER] = p_rxr;
  end
  assign p_txr = txr[PEER]; assign p_rxv = rxv[PEER]; assign p_rxd = rxd[PEER];
  assign p_rxs = rxs[PEER]; assign p_rxe = rxe[PEER];
  logic [31:0] s_sink, s_frame, s_rx;
  noc_top u_noc (.clk(nclk), .rst_n(nrst_n), .tx_data(txd), .tx_valid(txv), .tx_ready(txr), .tx_sop(txs),
    .tx_eop(txe), .rx_data(rxd), .rx_valid(rxv), .rx_ready(rxr), .rx_sop(rxs), .rx_eop(rxe),
    .stat_sink_pkts(s_sink), .stat_framing_errs(s_frame), .stat_rx_pkts(s_rx));
endmodule
