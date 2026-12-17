// FMC card with external level translation. Keep camera-domain tap and token CDCs here.
module pcam_rx_axis (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF BAYER, ASSOCIATED_RESET reset:pipeline_resetn, FREQ_HZ 125000000" *)
    input wire clk,
    input wire reset, cam_pwup, frame_open,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 cam_clk_p CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME cam_clk_p, FREQ_HZ 250000000" *)
    input wire cam_clk_p,
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 cam_clk_n CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME cam_clk_n, FREQ_HZ 250000000" *)
    input wire cam_clk_n,
    input wire [1:0] cam_data_p, cam_data_n,
    input wire cam_lp0_p, cam_lp0_n, cam_lpclk_p, cam_lpclk_n,
    input wire verdict_ready, isp_done, published,
    input wire [31:0] isp_status,
    input wire [19:0] tap_control,
    output wire [255:0] monitor,
    output wire verdict_valid, verdict_good, recover,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 pipeline_resetn RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME pipeline_resetn, POLARITY ACTIVE_LOW" *)
    output wire pipeline_resetn,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TDATA" *)
    output wire [23:0] bayer_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TVALID" *)
    output wire bayer_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TREADY" *)
    input wire bayer_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TUSER" *)
    output wire bayer_sof,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TLAST" *)
    output wire bayer_eol,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TKEEP" *)
    output wire [2:0] bayer_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TSTRB" *)
    output wire [2:0] bayer_strb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TID" *)
    output wire bayer_id,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TDEST" *)
    output wire bayer_dest
);
    wire [17:0] tap_settings = tap_control[17:0];
    wire tap_strobe = tap_control[18], capture_armed = tap_control[19];
    wire byte_clk, rx_reset, rx_valid;
    wire [31:0] rx_token;
    wire [17:0] sample_taps;
    wire load_taps;
    wire recover_byte, fifo_reset;
    wire pipeline_reset = reset || recover;
    assign pipeline_resetn = !pipeline_reset;
    pcam_tile_recovery watchdog (.clk, .reset, .powered(cam_pwup), .published, .recover);
    camera_tap_control tuning (.clk, .reset, .byte_clk, .tap_settings, .tap_strobe, .sample_taps, .load_taps);
    camera_rx #(.TUNE(1)) receiver (
        .hs_clk_p(cam_clk_p), .hs_clk_n(cam_clk_n), .hs_p(cam_data_p), .hs_n(cam_data_n),
        .lp0_p(cam_lp0_p), .lp0_n(cam_lp0_n), .lpclk_p(cam_lpclk_p), .lpclk_n(cam_lpclk_n),
        .reset(reset || !cam_pwup), .mode(1'b1), .debug_clk(clk), .tap_settings(sample_taps), .load_taps,
        // VIO monitor bits 17 and 16:7 expose ATG done and program status.
        .debug_status({14'd0,isp_done,isp_status[9:0],capture_armed}),
        .monitor, .byte_clk, .rx_reset, .token(rx_token), .valid(rx_valid)
    );

    reg reset_on_byte_clock;
    xpm_cdc_async_rst #(.RST_ACTIVE_HIGH(1), .DEST_SYNC_FF(4)) recovery_cdc (
        .src_arst(recover), .dest_clk(byte_clk), .dest_arst(recover_byte)
    );
    // Reset the write side in its byte-clock domain without resetting the PHY taps.
    always_ff @(posedge byte_clk) reset_on_byte_clock <= recover_byte;
    assign fifo_reset = rx_reset || reset_on_byte_clock;
    localparam int TOKEN_DEPTH = 4096;
    wire token_wr_busy, token_rd_busy, token_full, token_empty, token_ready;
    wire [31:0] token;
    reg rx_overflow;
    wire overflow;
    always_ff @(posedge byte_clk or posedge rx_reset) begin
        if (rx_reset || recover_byte) rx_overflow <= 0;
        else if (rx_valid && (token_full || token_wr_busy)) rx_overflow <= 1;
    end
    xpm_cdc_single #(.SRC_INPUT_REG(0), .DEST_SYNC_FF(3), .INIT_SYNC_FF(1)) overflow_cdc (
        .src_clk(byte_clk), .src_in(rx_overflow), .dest_clk(clk), .dest_out(overflow)
    );
    // Absorb sensor bursts during downstream stalls.
    xpm_fifo_async #(
        .FIFO_MEMORY_TYPE("block"), .FIFO_WRITE_DEPTH(TOKEN_DEPTH), .WRITE_DATA_WIDTH(32),
        .READ_DATA_WIDTH(32), .READ_MODE("fwft"), .FIFO_READ_LATENCY(0), .CDC_SYNC_STAGES(3)
    ) raw_queue (
        .rst(fifo_reset), .wr_clk(byte_clk), .wr_en(rx_valid && !recover_byte && !token_full && !token_wr_busy),
        .din(rx_token), .full(token_full), .wr_rst_busy(token_wr_busy),
        .rd_clk(clk), .rd_en(!token_empty && !token_rd_busy && token_ready),
        .dout(token), .empty(token_empty), .rd_rst_busy(token_rd_busy),
        .sleep(1'b0), .injectsbiterr(1'b0), .injectdbiterr(1'b0)
    );

    wire raw_valid, raw_sof, raw_eol, raw_ready, raw_fault;
    wire [15:0] raw_pair;

    // Never open a frame after a failed readback or timeout. The tile watchdog
    // restarts both the AXI Traffic Generator and the video IP on local recovery.
    wire configured = !pipeline_reset && isp_done && isp_status[1:0] == 2'b01;
    wire fault = capture_armed && overflow;
    pcam_token_video tokens (
        .clk, .reset(pipeline_reset), .frame_open(frame_open && configured && capture_armed && !fault),
        .token_valid(!token_empty && !token_rd_busy), .token_ready, .token,
        .raw_valid, .raw_sof, .raw_eol, .raw_ready, .raw_pair, .verdict_valid, .verdict_good,
        .verdict_ready(verdict_ready), .fault(raw_fault)
    );


    assign raw_ready = configured && bayer_ready;
    // CSI parsing retains the upper eight RAW10 bits. Keep the original lane order.
    assign bayer_data = {raw_pair[15:8], 4'd0, raw_pair[7:0], 4'd0};
    assign bayer_valid = raw_valid && configured;
    assign bayer_sof = raw_sof;
    assign bayer_eol = raw_eol;
    assign bayer_keep = 3'b111;
    assign bayer_strb = 3'b111;
    assign bayer_id = 1'b0;
    assign bayer_dest = 1'b0;


endmodule
