`timescale 1ns/1ps

module scu200_pcie_reference_buffer (
    (* X_INTERFACE_INFO = "xilinx.com:interface:diff_clock:1.0 REFCLK CLK_P" *)
    input wire refclk_p,
    (* X_INTERFACE_INFO = "xilinx.com:interface:diff_clock:1.0 REFCLK CLK_N" *)
    input wire refclk_n,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 perst_n RST", X_INTERFACE_PARAMETER = "XIL_INTERFACENAME perst_n, POLARITY ACTIVE_LOW" *)
    input wire perst_n,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 sys_rst_n RST", X_INTERFACE_PARAMETER = "XIL_INTERFACENAME sys_rst_n, POLARITY ACTIVE_LOW" *)
    output wire sys_rst_n,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 sys_clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME sys_clk, FREQ_HZ 100000000" *)
    output wire sys_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 sys_clk_gt CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME sys_clk_gt, FREQ_HZ 100000000" *)
    output wire sys_clk_gt
);
    IBUF perst_buffer (.I(perst_n), .O(sys_rst_n));
    IBUFDS_GTE4 reference_buffer (.I(refclk_p), .IB(refclk_n), .CEB(1'b0), .O(sys_clk_gt), .ODIV2(sys_clk));
endmodule
