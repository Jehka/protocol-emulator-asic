// SPDX-License-Identifier: Apache-2.0
// flit_link.sv -- far end of the flit link: sits between four plus four wires and one
// miniNOC endpoint, in the fabric's own clock domain. Not part of the chip.
// CHECK=0 removes the CRC and length checks, as a control for the fault campaign.
module flit_link #(parameter int HALF = 8, parameter int RETRY = 60000, parameter bit CHECK = 1) (
  input  logic        clk, rst_n,
  // from the chip
  input  logic        rx_frm_n, rx_ck, rx_d,
  output logic        rx_ack,
  // to the chip
  output logic        tx_frm_n, tx_ck, tx_d,
  input  logic        tx_ack,
  // miniNOC endpoint
  output logic [63:0] ep_tx_data, output logic ep_tx_valid, ep_tx_sop, ep_tx_eop,
  input  logic        ep_tx_ready,
  input  logic [63:0] ep_rx_data, input logic ep_rx_valid, ep_rx_sop, ep_rx_eop,
  output logic        ep_rx_ready,
  output logic [15:0] n_ok, n_bad, n_dup, n_resent
);
  function automatic logic [7:0] crc8(input logic [71:0] d);
    logic [7:0] c;
    c = '0;
    for (int i = 71; i >= 0; i--) c = {c[6:0], 1'b0} ^ ((c[7] ^ d[i]) ? 8'h07 : 8'h00);
    return c;
  endfunction

  // ---------------------------------------------------------- chip -> fabric
  logic [2:0] frm_q, ck_q; logic [1:0] d_q;
  always_ff @(posedge clk)
    if (!rst_n) begin frm_q <= '1; ck_q <= '0; d_q <= '0; end
    else begin frm_q <= {frm_q[1:0], rx_frm_n}; ck_q <= {ck_q[1:0], rx_ck}; d_q <= {d_q[0], rx_d}; end
  wire start = frm_q[2] && !frm_q[1], stop = !frm_q[2] && frm_q[1];
  logic [79:0] sh; logic [7:0] n; logic expect_seq, check;
  wire good = !CHECK || (n == 8'd80 && sh[79:75] == 5'b10100 && crc8(sh[79:8]) == sh[7:0]);
  wire mine = !CHECK || sh[74] == expect_seq;
  always_ff @(posedge clk)
    if (!rst_n) begin
      sh <= '0; n <= '0; expect_seq <= 1'b0; check <= 1'b0; rx_ack <= 1'b0; ep_tx_valid <= 1'b0;
      ep_tx_data <= '0; ep_tx_sop <= 1'b0; ep_tx_eop <= 1'b0; n_ok <= '0; n_bad <= '0; n_dup <= '0;
    end else begin
      check <= stop;
      if (start) begin n <= '0; rx_ack <= 1'b0; end
      else if (!frm_q[1] && ck_q[1] && !ck_q[2]) begin
        sh <= {sh[78:0], d_q[1]}; if (n != '1) n <= n + 1'b1;
      end
      if (check) begin
        if (!good) n_bad <= n_bad + 1'b1;
        else if (!mine) begin n_dup <= n_dup + 1'b1; rx_ack <= 1'b1; end   // our ACK was lost
        else begin
          ep_tx_valid <= 1'b1; ep_tx_data <= sh[71:8]; ep_tx_sop <= sh[73]; ep_tx_eop <= sh[72];
        end
      end
      if (ep_tx_valid && ep_tx_ready) begin      // ACK only once the fabric has the flit
        ep_tx_valid <= 1'b0; expect_seq <= !expect_seq; rx_ack <= 1'b1; n_ok <= n_ok + 1'b1;
      end
    end

  // ---------------------------------------------------------- fabric -> chip
  typedef enum logic [2:0] {IDLE, LOW, HIGH, TAIL, WAITACK, GAP} st_e;
  st_e st; logic [79:0] fr; logic [6:0] left; logic [16:0] t; logic seq; logic [2:0] ack_q;
  wire [71:0] body = {5'b10100, seq, ep_rx_sop, ep_rx_eop, ep_rx_data};
  assign tx_d = fr[79];
  always_ff @(posedge clk) begin
    ep_rx_ready <= 1'b0;
    if (!rst_n) begin
      st <= IDLE; tx_frm_n <= 1'b1; tx_ck <= 1'b0; fr <= '0; left <= '0; t <= '0; seq <= 1'b0;
      ack_q <= '0; n_resent <= '0;
    end else begin
      ack_q <= {ack_q[1:0], tx_ack};
      t <= t + 1'b1;
      case (st)
        IDLE: if (ep_rx_valid && !ep_rx_ready) begin
          fr <= {body, crc8(body)}; left <= 7'd79; tx_frm_n <= 1'b0; t <= '0; st <= LOW;
        end
        LOW:  if (t == 17'(HALF-1)) begin tx_ck <= 1'b1; t <= '0; st <= HIGH; end
        HIGH: if (t == 17'(HALF-1)) begin
          tx_ck <= 1'b0; t <= '0; fr <= fr << 1; left <= left - 1'b1; st <= st_e'((left == '0) ? TAIL : LOW);
        end
        TAIL: if (t == 17'(HALF-1)) begin tx_frm_n <= 1'b1; t <= '0; st <= WAITACK; end
        WAITACK:
          if (ack_q[1]) begin ep_rx_ready <= 1'b1; seq <= !seq; t <= '0; st <= GAP; end
          else if (t == 17'(RETRY)) begin n_resent <= n_resent + 1'b1; t <= '0; st <= IDLE; end
        default: if (t == 17'(4*HALF)) st <= IDLE;
      endcase
    end
  end
endmodule
