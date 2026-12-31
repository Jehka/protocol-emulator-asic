// SPDX-License-Identifier: Apache-2.0
// zed_top.v -- pads around zed_core. Plain Verilog so a block design can reference it.
module zed_top (
  (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk_chip CLK" *) input wire clk_chip,
  (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk_noc CLK" *)  input wire clk_noc,
  input  wire [4:0] gpio_o,    // PS EMIO outputs: [0] SCK [1] CSn [2] MOSI [3] reset [4] unused
  output wire [4:0] gpio_i,    // PS EMIO inputs, bit 4 is MISO
  input  wire       sw0,       // up: link on the Pmod pins. down: link inside the FPGA
  inout  wire [7:0] ja, inout wire [7:0] jb,
  output wire [7:0] led
);
  wire [7:0] ja_o, ja_oe, jb_o, jb_oe; wire miso;
  assign gpio_i = {miso, gpio_o[3:0]};
  genvar i;
  generate for (i = 0; i < 8; i = i + 1) begin : g_pad
    assign ja[i] = ja_oe[i] ? ja_o[i] : 1'bz;
    assign jb[i] = jb_oe[i] ? jb_o[i] : 1'bz;
  end endgenerate
  zed_core u_core (.clk_chip(clk_chip), .clk_noc(clk_noc), .host_rst(gpio_o[3]), .host_sck(gpio_o[0]),
    .host_csn(gpio_o[1]), .host_mosi(gpio_o[2]), .host_miso(miso), .use_pins_i(sw0),
    .ja_i(ja), .ja_o(ja_o), .ja_oe(ja_oe), .jb_i(jb), .jb_o(jb_o), .jb_oe(jb_oe), .led(led));
endmodule
