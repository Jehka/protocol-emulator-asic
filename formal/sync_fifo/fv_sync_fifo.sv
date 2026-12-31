// SPDX-License-Identifier: Apache-2.0
// Formal harness for sync_fifo (method carried over from miniNOC/formal).
// P1 never more than DEPTH entries      P2 valid/ready agree with the count
// P3 a tracked word comes out unchanged and in order (hence: none lost, none
//    duplicated, for an arbitrary word)
module fv_sync_fifo #(parameter int WIDTH = 4, parameter int DEPTH = 8) (
  input logic clk, input logic [WIDTH-1:0] din, input logic push_v, input logic pop_r,
  input logic track);
  localparam int AW = $clog2(DEPTH);
  logic rst_n = 1'b0;
  always_ff @(posedge clk) rst_n <= 1'b1;
  logic in_rdy, out_v; logic [WIDTH-1:0] dout; logic [AW:0] count;
  sync_fifo #(.WIDTH(WIDTH), .DEPTH(DEPTH)) dut (.clk(clk), .rst_n(rst_n), .in_data_i(din),
    .in_valid_i(push_v), .in_ready_o(in_rdy), .out_data_o(dout), .out_valid_o(out_v),
    .out_ready_i(pop_r), .count_o(count));
  wire push = push_v && in_rdy, pop = pop_r && out_v;

  // reference model: occupancy, plus one tracked word and how many are ahead of it
  logic [AW:0] n = '0, ahead = '0; logic tracking = 1'b0, done = 1'b0; logic [WIDTH-1:0] word = '0;
  always_ff @(posedge clk) if (rst_n) begin
    n <= n + (AW+1)'(push) - (AW+1)'(pop);
    if (push && track && !tracking && !done) begin
      tracking <= 1'b1; word <= din; ahead <= n - (AW+1)'(pop);
    end else if (tracking && pop) begin
      if (ahead == '0) begin tracking <= 1'b0; done <= 1'b1; end
      else ahead <= ahead - 1'b1;
    end
  end

  always_comb if (rst_n) begin
    P1: assert (count <= DEPTH);
    P2a: assert (count == n);
    P2b: assert (out_v == (n != 0));
    P2c: assert (in_rdy == (n != DEPTH));
    if (tracking && ahead == '0) begin
      P3a: assert (out_v);
      P3b: assert (dout == word);
    end
    // helper for induction: where the tracked word sits
    H1: assert (!tracking || ahead < n);
`ifndef NO_HELPER
    H2: assert (!tracking || hmem == word);
`endif
  end
  // run.sh ties these to dut.rptr and dut.mem[i] after flattening
  (* keep *) wire [AW:0] rp;
  (* keep *) wire [WIDTH-1:0] m0, m1, m2, m3, m4, m5, m6, m7;
  wire [AW-1:0] slot = rp[AW-1:0] + ahead[AW-1:0];
  logic [WIDTH-1:0] hmem;
  always_comb case (slot)
    3'd0: hmem = m0; 3'd1: hmem = m1; 3'd2: hmem = m2; 3'd3: hmem = m3;
    3'd4: hmem = m4; 3'd5: hmem = m5; 3'd6: hmem = m6; default: hmem = m7;
  endcase
  always_ff @(posedge clk) C1: cover (done && n == DEPTH);
endmodule
