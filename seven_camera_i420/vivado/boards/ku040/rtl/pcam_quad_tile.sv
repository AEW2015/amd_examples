// Keep two 320x240 tiles in the external Y and UV Block Memory Generator cells.
// Two 12-bit Y,Cb,Cr samples occupy each AXI beat (two pixels per clock).
module pcam_quad_tile (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF VIDEO, ASSOCIATED_RESET reset, FREQ_HZ 125000000" *)
    input wire clk,
    input wire reset,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 VIDEO TDATA" *)
    input wire [71:0] yuv,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 VIDEO TVALID" *)
    input wire color_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 VIDEO TREADY" *)
    output wire color_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 VIDEO TUSER" *)
    input wire sof,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 VIDEO TLAST" *)
    input wire eol,
    output wire [16:0] write_address, read_address,
    output wire [15:0] chroma_write_address, chroma_read_address,
    output wire [15:0] y_data, uv_data,
    output wire store_pair, store_chroma,
    input wire [15:0] y_pair, chroma_pair,
    input logic verdict_valid, verdict_good,
    output logic frame_open, verdict_ready, available,
    input logic snapshot, leased,
    input logic [15:0] read_index,
    input logic [14:0] chroma_read_index,
    output logic [31:0] pixels,
    input wire recover,
    output wire published
);
    localparam int WORDS = 160 * 240;
    localparam int CHROMA_WORDS = WORDS / 2;

    assign color_ready = 1'b1;
    // Retain every fourth pixel. Only the first luma sample in a pair is used.
    wire [33:0] color_word = {sof,eol,yuv[35:28],yuv[47:40],yuv[23:16],yuv[11:4]};
    logic [9:0] pair_x, row;
    logic [15:0] write_index;
    logic [14:0] chroma_write_index;
    logic [15:0] first_sample;
    logic [7:0] first_y;
    logic latest, read_slot, complete, writing;
    wire write_slot = available && !latest;
    assign write_address = {1'b0,write_index} + (write_slot ? 17'(WORDS) : 17'd0);
    assign read_address = {1'b0,read_index} + (read_slot ? 17'(WORDS) : 17'd0);
    assign chroma_write_address = {1'b0,chroma_write_index} + (write_slot ? 16'(CHROMA_WORDS) : 16'd0);
    assign chroma_read_address = {1'b0,chroma_read_index} + (read_slot ? 16'(CHROMA_WORDS) : 16'd0);
    wire recovering = recover;
    wire selected = !recovering && writing && row >= 6 && row < 966 && row[1:0] == 2 &&
                    pair_x >= 4 && pair_x < 644 && !color_word[33];
    assign store_pair = color_valid && selected && pair_x[1:0] == 2;
    // Preserve one chroma row per two retained luma rows, beginning at source row six.
    assign store_chroma = store_pair && row[2];
    assign pixels = {chroma_pair[15:8], y_pair[15:8], chroma_pair[7:0], y_pair[7:0]};
    assign frame_open = !reset && !recovering && !complete && (!leased || read_slot != write_slot);
    assign verdict_ready = !recovering && verdict_valid && (!verdict_good || complete);
    assign published = verdict_ready && verdict_good &&
                       write_index == 16'(WORDS) && chroma_write_index == 15'(CHROMA_WORDS);


    assign y_data = {color_word[7:0],first_y};
    assign uv_data = first_sample;
    always_ff @(posedge clk) begin
        if (reset) begin
            latest <= 0;
            available <= 0;
            read_slot <= 0;
            complete <= 0;
            writing <= 0;
            pair_x <= 0;
            row <= 0;
            write_index <= 0;
            chroma_write_index <= 0;
        end else if (recovering) begin
            // Keep serving the last committed bank while the capture path restarts.
            if (snapshot) read_slot <= latest;
            complete <= 0;
            writing <= 0;
            pair_x <= 0;
            row <= 0;
            write_index <= 0;
            chroma_write_index <= 0;
        end else begin
            if (snapshot) read_slot <= latest;
            if (color_valid && color_word[33]) begin
                pair_x <= 1;
                row <= 0;
                write_index <= 0;
                chroma_write_index <= 0;
                writing <= 1;
            end else if (color_valid && writing) begin
                if (selected && pair_x[1:0] == 0) begin
                    first_sample <= {color_word[31:24],color_word[15:8]};
                    first_y <= color_word[7:0];
                end
                if (store_pair) write_index <= write_index + 1'b1;
                if (store_chroma) chroma_write_index <= chroma_write_index + 1'b1;
                if (color_word[32]) begin
                    pair_x <= 0;
                    row <= row + 1'b1;
                    if (row == 971) begin
                        complete <= 1;
                        writing <= 0;
                    end
                end else pair_x <= pair_x + 1'b1;
            end
            if (verdict_ready) begin
                if (published) begin
                    latest <= write_slot;
                    available <= 1;
                end
                complete <= 0;
                writing <= 0;
            end
        end
    end
endmodule
