`timescale 1ns/1ps

// Non-stallable OV5640 input. A malformed frame ends with an ordered abort
// record. The next VSYNC can start capture without clearing diagnostics.
module dvp_video_recovery #(
    parameter int LINE_BYTES = 3840,
    parameter int FRAME_LINES = 1080,
    parameter int FIFO_DEPTH = 2048
) (
    input  logic clk, ref200, reset, dvp_pclk, dvp_href, dvp_vsync,
    input  logic [7:0] dvp_data,
    input  logic uyvy,
    output logic word_valid, word_sof, word_eol, word_fault,
    output logic [31:0] word_data,
    output logic [63:0] word_frame_id, word_capture_ticks,
    output logic word_metadata_valid, input_loss,
    output logic [7:0] diagnostics
);
    localparam int BYTE_BITS = $clog2(LINE_BYTES + 1);
    localparam int LINE_BITS = $clog2(FRAME_LINES + 1);
    localparam int RECORD_BITS = 163;

    if (LINE_BYTES < 4 || LINE_BYTES % 4 != 0 || FRAME_LINES < 1)
        initial $fatal(1, "Invalid DVP capture geometry");

    wire pclk;
    BUFG pclk_buffer (.I(dvp_pclk), .O(pclk));

    (* ASYNC_REG = "TRUE" *) logic [7:0] capture_reset_pipe = '1;
    logic pack_uyvy;
    logic fifo_reset = 1;
    wire capture_reset = capture_reset_pipe[7];
    // Initialize asserted so FIFO reset cannot pulse while the FPGA starts.
    // Async assertion also covers a stopped sensor clock.
    always_ff @(posedge pclk or posedge reset) begin
        if (reset) capture_reset_pipe <= '1;
        else capture_reset_pipe <= {capture_reset_pipe[6:0], 1'b0};
    end
    // The XPM reset pin is driven by a register clocked by the FIFO write clock.
    always_ff @(posedge pclk) fifo_reset <= capture_reset;

    xpm_cdc_single #(.DEST_SYNC_FF(3), .SRC_INPUT_REG(1), .INIT_SYNC_FF(1)) packing_sync (
        .src_clk(ref200), .src_in(uyvy), .dest_clk(pclk), .dest_out(pack_uyvy)
    );

    logic [63:0] video_ticks = 0, gray_ticks = 0;
    wire [63:0] next_ticks = video_ticks + 1'b1;
    always_ff @(posedge clk) begin
        if (reset) begin
            video_ticks <= 0;
            gray_ticks <= 0;
        end else begin
            video_ticks <= next_ticks;
            gray_ticks <= next_ticks ^ (next_ticks >> 1);
        end
    end

    wire [63:0] sampled_gray;
    logic [63:0] sampled_ticks;
    xpm_cdc_array_single #(.WIDTH(64), .DEST_SYNC_FF(3), .SRC_INPUT_REG(0), .INIT_SYNC_FF(1)) timestamp_sync (
        .src_clk(clk), .src_in(gray_ticks), .dest_clk(pclk), .dest_out(sampled_gray)
    );
    always_comb begin
        sampled_ticks[63] = sampled_gray[63];
        for (int bit_index = 62; bit_index >= 0; bit_index--)
            sampled_ticks[bit_index] = sampled_ticks[bit_index + 1] ^ sampled_gray[bit_index];
    end

    logic previous_vsync, previous_href, capturing, abort_pending;
    logic [BYTE_BITS-1:0] byte_index;
    logic [LINE_BITS-1:0] line_index;
    logic [7:0] byte0, byte1, byte2;
    logic [31:0] line_tail;
    logic [63:0] frame_id, capture_ticks;
    logic [7:0] seen_pclk;
    logic full, empty, write_busy, read_busy;
    logic queued_abort;
    logic [RECORD_BITS-1:0] queued;

    wire active_href = dvp_href && !dvp_vsync;
    wire start_frame = dvp_vsync && !previous_vsync;
    wire end_line = capturing && previous_href && !active_href;
    wire last_byte = byte_index == BYTE_BITS'(LINE_BYTES - 1);
    wire last_line = line_index == LINE_BITS'(FRAME_LINES - 1);
    wire fifo_ready = !capture_reset && !fifo_reset && !write_busy && !full;
    wire take_byte = capturing && active_href && byte_index < BYTE_BITS'(LINE_BYTES);
    wire [31:0] pixels = pack_uyvy ? {byte2, dvp_data, byte0, byte1} : {dvp_data, byte2, byte1, byte0};
    wire emit_body = take_byte && byte_index[1:0] == 3 && !last_byte;
    // Defer EOL until HREF drops. A short or overlong line can never present
    // a valid EOL, including on the last line of the picture.
    wire emit_tail = end_line && byte_index == BYTE_BITS'(LINE_BYTES);
    wire short_line = end_line && !emit_tail;
    wire long_line = capturing && active_href && !take_byte;
    wire early_vsync = start_frame && capturing && !(emit_tail && last_line);
    wire fifo_loss = (emit_body || emit_tail) && !fifo_ready;
    wire frame_fault = short_line || long_line || early_vsync || fifo_loss;
    wire write_abort = abort_pending || frame_fault;
    wire write_word = (emit_body || emit_tail) && !write_abort;
    wire first_word = line_index == 0 &&
                     ((emit_body && byte_index == BYTE_BITS'(3)) || (emit_tail && LINE_BYTES == 4));
    wire push = fifo_ready && (write_abort || write_word);
    wire [RECORD_BITS-1:0] record = write_abort ? {1'b1, {(RECORD_BITS-1){1'b0}}} :
        {1'b0, frame_id, capture_ticks, first_word, emit_tail, emit_tail ? line_tail : pixels};

    always_ff @(posedge pclk) begin
        previous_vsync <= dvp_vsync;
        previous_href <= active_href;
        if (capture_reset) begin
            previous_vsync <= dvp_vsync;
            previous_href <= 0;
            capturing <= 0;
            abort_pending <= 0;
            byte_index <= 0;
            line_index <= 0;
            frame_id <= 0;
            capture_ticks <= 0;
            seen_pclk <= 0;
        end else begin
            abort_pending <= write_abort && !push;
            seen_pclk <= seen_pclk | {
                fifo_loss, early_vsync, long_line, short_line,
                push && write_word && emit_tail && last_line,
                push && write_word && first_word, active_href, start_frame
            };
            if (start_frame) begin
                frame_id <= frame_id + 1'b1;
                capture_ticks <= sampled_ticks;
                capturing <= fifo_ready;
                byte_index <= 0;
                line_index <= 0;
            end else if (frame_fault) begin
                capturing <= 0;
            end else if (emit_tail) begin
                byte_index <= 0;
                line_index <= line_index + 1'b1;
                capturing <= !last_line;
            end else if (take_byte) begin
                byte_index <= byte_index + 1'b1;
                case (byte_index[1:0])
                    0: byte0 <= dvp_data;
                    1: byte1 <= dvp_data;
                    2: byte2 <= dvp_data;
                    3: if (last_byte) line_tail <= pixels;
                endcase
            end
        end
    end

    wire read_record = !reset && !empty && !read_busy;
    xpm_fifo_async #(
        .FIFO_MEMORY_TYPE("block"), .FIFO_WRITE_DEPTH(FIFO_DEPTH),
        .WRITE_DATA_WIDTH(RECORD_BITS), .READ_DATA_WIDTH(RECORD_BITS),
        .READ_MODE("fwft"), .FIFO_READ_LATENCY(0), .CDC_SYNC_STAGES(3),
        .RELATED_CLOCKS(0), .USE_ADV_FEATURES("0000"), .SIM_ASSERT_CHK(1)
    ) fifo (
        .rst(fifo_reset), .wr_clk(pclk), .wr_en(push), .din(record), .full(full), .wr_rst_busy(write_busy),
        .rd_clk(clk), .rd_en(read_record), .dout(queued), .empty(empty), .rd_rst_busy(read_busy),
        .sleep(1'b0), .injectsbiterr(1'b0), .injectdbiterr(1'b0)
    );

    xpm_cdc_array_single #(.WIDTH(8), .DEST_SYNC_FF(3), .SRC_INPUT_REG(0), .INIT_SYNC_FF(1)) seen_sync (
        .src_clk(pclk), .src_in(seen_pclk), .dest_clk(clk), .dest_out(diagnostics)
    );
    assign {queued_abort, word_frame_id, word_capture_ticks, word_sof, word_eol, word_data} = queued;
    assign word_fault = read_record && queued_abort;
    assign word_valid = read_record && !queued_abort;
    assign word_metadata_valid = word_valid;
    assign input_loss = |diagnostics[7:4];
endmodule
