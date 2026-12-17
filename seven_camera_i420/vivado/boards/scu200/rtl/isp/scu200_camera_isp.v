// J31 and J26 share the same adapter, instantiated once per CSI receiver.
// AMD Video Demosaic and VPSS perform the image processing. This module
// keeps the sensor identity through their line delays and uses the status
// of the channel's AXI Traffic Generator to admit only configured frames.
module scu200_camera_isp #(
    parameter RAW10 = 0
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME clk, ASSOCIATED_BUSIF RAW:BAYER, ASSOCIATED_RESET reset, FREQ_HZ 100000000" *)
    input wire clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME reset, POLARITY ACTIVE_HIGH" *)
    input wire reset,
    output wire ctrl_core_en,
    output wire [1:0] active_lanes,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RAW TDATA" *)
    input wire [23:0] raw_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RAW TVALID" *)
    input wire raw_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RAW TUSER" *)
    input wire raw_sof,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RAW TLAST" *)
    input wire raw_eol,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RAW TDEST" *)
    input wire [9:0] raw_dest,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 RAW TREADY" *)
    output wire raw_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TDATA" *)
    output wire [23:0] bayer_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TVALID" *)
    output wire bayer_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TUSER" *)
    output wire bayer_sof,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TLAST" *)
    output wire bayer_eol,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TREADY" *)
    input wire bayer_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TKEEP" *)
    output wire [2:0] bayer_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TSTRB" *)
    output wire [2:0] bayer_strb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TID" *)
    output wire bayer_id,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 BAYER TDEST" *)
    output wire bayer_dest,

    input wire isp_done,
    input wire [31:0] isp_status,
    input wire word_valid, word_sof,
    input wire word_eol,
    output wire [7:0] video_status,
    output wire [63:0] word_frame_id, word_capture_ticks,
    output wire word_metadata_valid,
    output wire word_fault
);
    // The board startup profile selects 2028x1080 for BOTH sensors.
    // Discard 27 pairs from each side, retaining RGGB phase and 960 pairs.
    localparam [9:0] CROP_FIRST = 27;
    localparam [9:0] CROP_LAST = 986;
    localparam [9:0] SENSOR_LAST = 1013;
    reg [9:0] sensor_pair = 0;
    reg first_line = 0;
    reg frame_configured = 0;
    reg input_loss = 0;
    wire configured = !reset && isp_done && isp_status[1:0] == 2'b01;
    wire config_failed = !reset && isp_done && !configured;
    wire [9:0] pair_number = raw_sof ? 0 : sensor_pair;
    wire forward_pair = frame_configured && pair_number >= CROP_FIRST && pair_number <= CROP_LAST;
    wire first_frame_pair = first_line && pair_number == CROP_FIRST;
    assign ctrl_core_en = 1'b1;
    assign active_lanes = 2'd1; // CSI uses a zero-based lane count.

    function [11:0] subtract_black(input [11:0] sample);
        subtract_black = sample > 256 ? sample - 12'd256 : 12'd0;
    endfunction

    assign raw_ready = !reset && (!forward_pair || bayer_ready);
    assign bayer_valid = !reset && raw_valid && forward_pair;
    assign bayer_sof = first_frame_pair;
    assign bayer_eol = pair_number == CROP_LAST;
    assign bayer_data = RAW10 ? {{raw_data[19:10], 2'b00}, {raw_data[9:0], 2'b00}} :
        {subtract_black(raw_data[23:12]), subtract_black(raw_data[11:0])};

    assign bayer_keep = 3'b111;
    assign bayer_strb = 3'b111;
    assign bayer_id = 1'b0;
    assign bayer_dest = 1'b0;

    reg [63:0] video_ticks = 0, sensor_frame_id = 0, capture_ticks = 0;
    reg [127:0] isp_metadata [0:3];
    reg [1:0] metadata_write = 0, metadata_read = 0;
    reg [2:0] metadata_count = 0;
    reg metadata_error = 0;
    wire queue_metadata = bayer_valid && bayer_ready && bayer_sof;
    wire pop_metadata = word_valid && word_sof && metadata_count != 0;
    wire push_metadata = queue_metadata && (metadata_count < 4 || pop_metadata);
    assign {word_frame_id, word_capture_ticks} = isp_metadata[metadata_read];
    assign word_metadata_valid = metadata_count != 0 && !metadata_error;
    assign word_fault = input_loss || metadata_error || config_failed;
    assign video_status = {config_failed, configured, word_fault,
                           word_valid && word_eol, word_valid && word_sof,
                           word_valid, raw_valid && raw_sof, raw_valid};

    always @(posedge clk) begin
        if (reset) begin
            sensor_pair <= 0;
            first_line <= 0;
            frame_configured <= 0;
            input_loss <= 0;
            video_ticks <= 0;
            sensor_frame_id <= 0;
            capture_ticks <= 0;
            metadata_write <= 0;
            metadata_read <= 0;
            metadata_count <= 0;
            metadata_error <= 0;
        end else begin
            video_ticks <= video_ticks + 1'b1;
            if (raw_valid && raw_ready) begin
                sensor_pair <= raw_eol ? 10'd0 : pair_number + 1'b1;
                if (raw_sof) begin
                    first_line <= 1;
                    frame_configured <= configured;
                    input_loss <= 0;
                    sensor_frame_id <= sensor_frame_id + 1'b1;
                    capture_ticks <= video_ticks;
                end
                if (raw_eol) first_line <= 0;
                if (raw_eol != (pair_number == SENSOR_LAST)) input_loss <= 1;
            end
            if (push_metadata) begin
                isp_metadata[metadata_write] <= {sensor_frame_id, capture_ticks};
                metadata_write <= metadata_write + 1'b1;
            end
            if (pop_metadata) metadata_read <= metadata_read + 1'b1;
            case ({push_metadata, pop_metadata})
                2'b10: metadata_count <= metadata_count + 1'b1;
                2'b01: metadata_count <= metadata_count - 1'b1;
                default: ;
            endcase
            if ((queue_metadata && !push_metadata) || (word_valid && word_sof && !pop_metadata))
                metadata_error <= 1;
        end
    end
endmodule

// VPSS emits two 12-bit 4:2:2 pixels in the low 48 bits of its RGB-width bus.
// Drop unused lanes and low bits. The camera FIFO always accepts one beat.
module scu200_yuyv_pack (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME clk, ASSOCIATED_BUSIF YUV, ASSOCIATED_RESET reset, FREQ_HZ 100000000" *)
    input wire clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME reset, POLARITY ACTIVE_HIGH" *)
    input wire reset,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TDATA" *)
    input wire [71:0] yuv_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TVALID" *)
    input wire yuv_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TUSER" *)
    input wire yuv_sof,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TLAST" *)
    input wire yuv_eol,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TREADY" *)
    output wire yuv_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TKEEP" *)
    input wire [8:0] yuv_keep,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TSTRB" *)
    input wire [8:0] yuv_strb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TID" *)
    input wire yuv_id,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 YUV TDEST" *)
    input wire yuv_dest,
    output reg word_valid = 0, word_sof = 0, word_eol = 0,
    output reg [31:0] word_data
);
    assign yuv_ready = !reset;
    always @(posedge clk) begin
        word_valid <= yuv_valid && !reset;
        word_sof <= yuv_sof && yuv_valid && !reset;
        word_eol <= yuv_eol && yuv_valid && !reset;
        word_data <= {yuv_data[47:40], yuv_data[35:28], yuv_data[23:16], yuv_data[11:4]};
    end
endmodule
