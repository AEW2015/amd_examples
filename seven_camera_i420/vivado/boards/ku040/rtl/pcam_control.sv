// Open-drain FMC control lines and synchronous power-on reset release.
module pcam_control (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME clk, ASSOCIATED_RESET reset:resetn, FREQ_HZ 125000000" *)
    input wire clk,
    input wire locked,
    input wire [3:0] controls,
    inout wire scl, sda,
    output wire [1:0] sense,
    output wire cam_pwup,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME reset, POLARITY ACTIVE_HIGH" *)
    output wire reset,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 resetn RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME resetn, POLARITY ACTIVE_LOW" *)
    output wire resetn
);
    IOBUF scl_buffer (.IO(scl), .I(1'b0), .T(!controls[0]), .O(sense[0]));
    IOBUF sda_buffer (.IO(sda), .I(1'b0), .T(!controls[1]), .O(sense[1]));
    assign cam_pwup = controls[2];
    xpm_cdc_async_rst #(.RST_ACTIVE_HIGH(1), .DEST_SYNC_FF(8), .INIT_SYNC_FF(1)) release_sync (
        .src_arst(!locked || controls[3]), .dest_clk(clk), .dest_arst(reset)
    );
    assign resetn = !reset;
endmodule
