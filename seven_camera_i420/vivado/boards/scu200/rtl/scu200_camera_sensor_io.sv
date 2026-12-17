// SCU200 camera control wiring shared by the preset clocks and per-sensor VIOs.
module scu200_camera_sensor_io (
    input wire ref200,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 video_clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME video_clk, ASSOCIATED_RESET dvp_reset, FREQ_HZ 100000000" *)
    input wire video_clk,
    input wire [7:0] ctl_j31, ctl_j26, ctl_dvp,
    input wire [7:0] status_j31, status_j26,
    input wire dvp_input_loss,
    output wire [15:0] probe_j31, probe_j26, probe_dvp,
    output wire camera_power, camera_aux, camera_power2, camera_aux2,
    inout wire camera_sda, camera_scl, camera_sda2, camera_scl2,
    output wire dvp_reset_n, dvp_pwdn, dvp_xclk,
    inout wire dvp_sda, dvp_scl,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 dvp_reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME dvp_reset, POLARITY ACTIVE_HIGH" *)
    output wire dvp_reset,
    output wire dvp_uyvy
);
    assign camera_power = ctl_j31[0];
    assign camera_aux = ctl_j31[2];
    assign camera_power2 = ctl_j26[0];
    assign camera_aux2 = ctl_j26[2];
    assign dvp_reset_n = ctl_dvp[0];
    assign dvp_pwdn = ctl_dvp[1];
    wire j31_scl_in, j31_sda_in, j26_scl_in, j26_sda_in, dvp_scl_in, dvp_sda_in;
    // Keep pad sensing and output enable explicit across the BD synthesis boundary.
    IOBUF j31_scl_io (.I(1'b0), .T(!ctl_j31[4]), .O(j31_scl_in), .IO(camera_scl));
    IOBUF j31_sda_io (.I(1'b0), .T(!ctl_j31[5]), .O(j31_sda_in), .IO(camera_sda));
    IOBUF j26_scl_io (.I(1'b0), .T(!ctl_j26[4]), .O(j26_scl_in), .IO(camera_scl2));
    IOBUF j26_sda_io (.I(1'b0), .T(!ctl_j26[5]), .O(j26_sda_in), .IO(camera_sda2));
    IOBUF dvp_scl_io (.I(1'b0), .T(!ctl_dvp[4]), .O(dvp_scl_in), .IO(dvp_scl));
    IOBUF dvp_sda_io (.I(1'b0), .T(!ctl_dvp[5]), .O(dvp_sda_in), .IO(dvp_sda));

    wire [12:0] video_status_ref;
    xpm_cdc_array_single #(.WIDTH(13), .DEST_SYNC_FF(3), .SRC_INPUT_REG(1), .INIT_SYNC_FF(1)) status_sync (
        .src_clk(video_clk), .src_in({status_j31[5:0],status_j26[5:0],dvp_input_loss}),
        .dest_clk(ref200), .dest_out(video_status_ref)
    );
    assign probe_j31 = {8'b0,video_status_ref[12:7],j31_sda_in,j31_scl_in};
    assign probe_j26 = {8'b0,video_status_ref[6:1],j26_sda_in,j26_scl_in};
    assign probe_dvp = {13'b0,video_status_ref[0],dvp_sda_in,dvp_scl_in};

    reg [2:0] xclk_divider = 0;
    always @(posedge ref200) xclk_divider <= xclk_divider + 1'b1;
    assign dvp_xclk = xclk_divider[2];
    wire enabled_video;
    xpm_cdc_single #(.DEST_SYNC_FF(3), .SRC_INPUT_REG(1), .INIT_SYNC_FF(1)) enable_sync (
        .src_clk(ref200), .src_in(dvp_reset_n && !dvp_pwdn), .dest_clk(video_clk), .dest_out(enabled_video)
    );
    assign dvp_reset = !enabled_video;
    // The startup script selects byte order before enabling sensor video.
    assign dvp_uyvy = ctl_dvp[3];
endmodule
