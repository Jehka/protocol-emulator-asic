// SPDX-License-Identifier: Apache-2.0
// host_spi.sv -- SPI mode-0 slave used by the host to load and run programs.
// Oversampled by clk: keep SCK <= clk/8. Command map: docs/isa.md
`default_nettype none
module host_spi (
  input  wire         clk,
  input  wire         rst_n,
  input  wire         sck_i, csn_i, mosi_i,     // asynchronous
  output logic        miso_o,
  output logic [1:0]  start_o, stop_o,          // pulses, one bit per engine
  output logic        clear_o,
  output logic        prog_we_o,
  output logic [6:0]  prog_addr_o,
  output logic [15:0] prog_data_o,
  output logic [1:0]  tx_push_o,
  output logic [7:0]  tx_data_o,
  input  wire  [7:0]  status_a_i, status_b_i,
  input  wire  [1:0]  cap_valid_i,
  input  wire  [32:0] cap_a_i, cap_b_i,         // {kind, data, timestamp}
  output logic [1:0]  cap_pop_o
);
  logic [2:0] sck_q;
  logic [1:0] csn_q, mosi_q;
  always_ff @(posedge clk)
    if (!rst_n) begin sck_q <= '0; csn_q <= '1; mosi_q <= '0; end
    else begin
      sck_q  <= {sck_q[1:0], sck_i};
      csn_q  <= {csn_q[0], csn_i};
      mosi_q <= {mosi_q[0], mosi_i};
    end
  wire sel  = !csn_q[1];
  wire rise = sel &&  sck_q[1] && !sck_q[2];
  wire fall = sel && !sck_q[1] &&  sck_q[2];

  logic [2:0] bitn;
  logic [6:0] sh;
  logic [7:0] cmd, out, hi;
  logic       have_cmd;
  logic [2:0] idx;          // byte index within a program write / capture record
  logic       hold_valid;   // capture record was valid when its first byte was sent
  wire  [7:0] rx  = {sh, mosi_q[1]};
  wire        rxd = rise && bitn == 3'd7;

  assign miso_o = out[7];

  // Commands 81 and 82 read engine A and engine B.
  wire        cap_sel   = cmd[1];
  wire        cap_valid = cap_valid_i[cap_sel];
  wire [32:0] cap_data  = cap_sel ? cap_b_i : cap_a_i;

  // Next byte of a capture record. Byte 0 is {valid, 6'b0, kind}.
  logic [7:0] cap_byte;
  always_comb
    if (!cap_valid) cap_byte = '0;            // never show stale or power-up contents
    else case (idx)
      3'd0:    cap_byte = {1'b1, 6'd0, cap_data[32]};
      3'd1:    cap_byte = cap_data[31:24];
      3'd2:    cap_byte = cap_data[23:16];
      3'd3:    cap_byte = cap_data[15:8];
      default: cap_byte = cap_data[7:0];
    endcase

  logic load;               // load `out` on the falling edge that ends a byte
  always_ff @(posedge clk) begin
    start_o <= '0; stop_o <= '0; clear_o <= 1'b0;
    prog_we_o <= 1'b0; tx_push_o <= '0; cap_pop_o <= '0;
    if (!rst_n) begin
      bitn <= '0; sh <= '0; cmd <= '0; out <= '0; hi <= '0; have_cmd <= 1'b0;
      idx <= '0; hold_valid <= 1'b0; load <= 1'b0;
      prog_addr_o <= '0; prog_data_o <= '0; tx_data_o <= '0;
    end else begin
      if (prog_we_o) prog_addr_o <= prog_addr_o + 1'b1;
      if (!sel) begin
        bitn <= '0; have_cmd <= 1'b0; idx <= '0; load <= 1'b0; out <= '0;
      end else begin
        if (rise) begin sh <= rx[6:0]; bitn <= bitn + 1'b1; end
        if (rxd) begin
          load <= 1'b1;
          if (!have_cmd) begin
            cmd <= rx; have_cmd <= 1'b1; idx <= '0;
          end else begin
            case (cmd)
              8'h01: begin start_o <= rx[1:0]; stop_o <= rx[3:2]; clear_o <= rx[4]; end
              8'h02: begin
                       if (idx == 3'd0)      begin prog_addr_o <= rx[6:0]; idx <= 3'd1; end
                       else if (idx == 3'd1) begin hi <= rx; idx <= 3'd2; end
                       else begin prog_data_o <= {hi, rx}; prog_we_o <= 1'b1; idx <= 3'd1; end
                     end
              8'h03: begin tx_data_o <= rx; tx_push_o <= 2'b01; end
              8'h04: begin tx_data_o <= rx; tx_push_o <= 2'b10; end
              default: ;
            endcase
          end
        end
        if (fall) begin
          load <= 1'b0;
          if (load) begin
            case (cmd)
              8'h80:   begin out <= idx[0] ? status_b_i : status_a_i; idx <= idx ^ 3'd1; end
              8'h81, 8'h82: begin
                out <= cap_byte;
                if (idx == 3'd0) hold_valid <= cap_valid;
                if (idx == 3'd4) begin cap_pop_o[cap_sel] <= hold_valid; idx <= '0; end
                else idx <= idx + 1'b1;
              end
              default: out <= '0;
            endcase
          end else out <= {out[6:0], 1'b0};
        end
      end
    end
  end
endmodule
`default_nettype wire
