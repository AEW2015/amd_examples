// Direct planar readout. One valid byte/cycle before the Ethernet FIFO
// applies backpressure. Hold the four selected BRAM banks through TLAST.
module mosaic_i420 (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF I420, ASSOCIATED_RESET reset, FREQ_HZ 125000000" *)
    input wire clk,
    input wire reset,
    input wire available_A, available_B, available_C, available_D,
    input wire [31:0] pixels_A, pixels_B, pixels_C, pixels_D,
    output wire snapshot, leased,
    output wire read_A, read_B, read_C, read_D,
    output logic [15:0] read_index,
    output logic [14:0] chroma_read_index,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 I420 TVALID" *)
    output logic valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 I420 TREADY" *)
    input wire ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 I420 TDATA" *)
    output logic [7:0] data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 I420 TLAST" *)
    output logic last
);
    logic drawing, request, pending;
    logic [21:0] period;
    logic [10:0] x, y;
    logic [1:0] plane;
    assign leased = drawing || request || pending || valid;
    assign snapshot = !reset && !leased && !period &&
                      available_A && available_B && available_C && available_D;
    wire advance = !valid || ready;
    wire luma = plane == 0;
    wire [9:0] pair_x = luma ? x[10:1] : x[9:0];
    wire [10:0] row = luma ? y : {y[9:0],1'b0};
    wire right = pair_x >= 480, bottom = row >= 540;
    wire [9:0] tile_x = right ? pair_x - 10'd480 : pair_x;
    wire [9:0] tile_y = bottom ? 10'(row - 11'd540) : row[9:0];
    wire inside_tile = tile_x >= 80 && tile_x < 400 && tile_y >= 30 && tile_y < 510;
    wire [9:0] active_x = tile_x - 10'd80;
    wire [9:0] active_y = tile_y - 10'd30;
    wire line_end = x == (luma ? 1919 : 959);
    wire plane_end = line_end && y == (luma ? 1087 : 543);
    logic [1:0] selection, selected, byte_lane, lane;
    logic inside_request, inside_response, matte, black, end_request, end_response;
    assign {read_D,read_C,read_B,read_A} = request && advance && inside_request ?
                                         (4'b0001 << selection) : 4'b0;
    wire [31:0] view = selected == 0 ? pixels_A : selected == 1 ? pixels_B :
                       selected == 2 ? pixels_C : pixels_D;

    always_ff @(posedge clk) begin
        if (reset) begin
            period <= 0;
            drawing <= 0;
            request <= 0;
            pending <= 0;
            valid <= 0;
            plane <= 0;
            x <= 0;
            y <= 0;
        end else begin
            if (period != 0) period <= period - 1'b1;
            if (snapshot) begin
                drawing <= 1;
                period <= 22'd4166666; // 125 MHz / 30
                plane <= 0;
                x <= 0;
                y <= 0;
            end
            if (advance) begin
                // Request stage. A 320x240 tile becomes a centered 640x480 image.
                request <= drawing;
                if (drawing) begin
                    read_index <= active_y[9:1] * 16'd160 + active_x[9:1];
                    chroma_read_index <= active_y[9:2] * 15'd160 + active_x[9:1];
                    selection <= {bottom,right};
                    byte_lane <= luma ? {active_x[0],1'b0} : {plane[1],1'b1};
                    inside_request <= inside_tile;
                    matte <= luma && row < 1080;
                    end_request <= plane_end && plane == 2;
                    if (line_end) begin
                        x <= 0;
                        if (plane_end) begin
                            y <= 0;
                            if (plane == 2) drawing <= 0;
                            else plane <= plane + 1'b1;
                        end else y <= y + 1'b1;
                    end else x <= x + 1'b1;
                end
                // One synchronous BRAM read, enabled only for the selected camera.
                pending <= request;
                selected <= selection;
                lane <= byte_lane;
                inside_response <= inside_request;
                black <= matte;
                end_response <= end_request;
                // Frame padding after row 1079 is 0x80 on all planes.
                valid <= pending;
                data <= inside_response ? view[lane*8+:8] : (black ? 8'd16 : 8'd128);
                last <= end_response;
            end
        end
    end
endmodule
