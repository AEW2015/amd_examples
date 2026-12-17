`timescale 1ns/1ps

// Reserve a slot at SOF, preserve non-stallable YUYV input through a FIFO,
// and publish the resulting I420 frame only after the AXI write fence.
module camera_i420_writer #(
    parameter int WIDTH = 1920, HEIGHT = 1080, CODED_HEIGHT = 1088,
    parameter int Y_PITCH = 2048, C_PITCH = 1024,
    parameter int SLOT_STRIDE = 4*1024*1024,
    parameter logic [63:0] CAMERA_BASE = 64'hB0000000,
    parameter int INPUT_DEPTH = 4096,
    parameter int FRAME_TIMEOUT_CYCLES = 50000000
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME clk, ASSOCIATED_BUSIF M_AXI, ASSOCIATED_RESET reset, FREQ_HZ 125000000" *)
    input logic clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME reset, POLARITY ACTIVE_HIGH" *)
    input logic reset,
    input logic word_valid, word_sof, word_eol, word_fault, word_metadata_valid,
    input logic [31:0] word_data,
    input logic [63:0] word_frame_id, word_ticks,
    // {start, frame id, capture ticks}, {grant, slot, token}, {done, good, token}
    output wire [128:0] request,
    input wire [65:0] allocation,
    output wire [65:0] completion,
    output logic [31:0] preallocation_drops,

    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWSIZE" *)
    output wire [2:0] awsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWBURST" *)
    output wire [1:0] awburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWVALID" *)
    output logic awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWREADY" *)
    input logic awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWADDR",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME M_AXI, PROTOCOL AXI4, READ_WRITE_MODE WRITE_ONLY, ADDR_WIDTH 64, DATA_WIDTH 256, NUM_WRITE_OUTSTANDING 8, SUPPORTS_NARROW_BURST 0" *)
    output logic [63:0] awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWLEN" *)
    output logic [7:0] awlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WVALID" *)
    output logic wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WREADY" *)
    input logic wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WDATA" *)
    output logic [255:0] wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WSTRB" *)
    output logic [31:0] wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WLAST" *)
    output logic wlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BVALID" *)
    input logic bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BREADY" *)
    output logic bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BRESP" *)
    input logic [1:0] bresp
);
    wire capture_grant, capture_slot, capture_start, capture_done, capture_good;
    wire [63:0] capture_token;
    logic [63:0] capture_done_token;
    assign request = {capture_start, word_frame_id, word_ticks};
    assign {capture_grant, capture_slot, capture_token} = allocation;
    assign completion = {capture_done, capture_good, capture_done_token};
    assign awsize = 3'd5;
    assign awburst = 2'b01;
    localparam int U_OFFSET = Y_PITCH * CODED_HEIGHT;
    localparam int V_OFFSET = U_OFFSET + C_PITCH * (CODED_HEIGHT/2);
    localparam int LINE_BITS = $clog2(HEIGHT + 1);
    localparam int AGE_BITS = $clog2(FRAME_TIMEOUT_CYCLES + 1);
    typedef enum logic [1:0] {WAIT_FRAME, RECEIVE, DISCARD, CLEAR_BUS_ERROR} state_t;
    state_t state;
    logic receive_words, slot;
    logic [LINE_BITS-1:0] lines;
    logic [AGE_BITS-1:0] age;
    logic fifo_full, fifo_empty, write_busy, read_busy;
    logic [33:0] fifo_word;
    logic receive_ready, pixel_valid, pixel_ready, converted_valid, converted_good;
    logic [1:0] pixel_plane;
    logic [10:0] pixel_x, pixel_y;
    logic [31:0] pixel_data;
    logic writer_idle, writer_error, writer_reset_done;

    if (WIDTH % 8 != 0 || HEIGHT % 2 != 0 || CODED_HEIGHT % 2 != 0 ||
        CODED_HEIGHT < HEIGHT || Y_PITCH < WIDTH || C_PITCH < WIDTH/2 ||
        SLOT_STRIDE < V_OFFSET + C_PITCH*(CODED_HEIGHT/2) ||
        SLOT_STRIDE % 4096 != 0 || CAMERA_BASE[11:0] != 0) begin
        initial $fatal(1, "Invalid camera capture storage geometry");
    end

    wire sof = word_valid && word_sof;
    wire start = capture_start && capture_grant;
    wire continuing = state == RECEIVE && receive_words && word_valid;
    wire can_write = !fifo_full && !write_busy;
    wire fifo_push = !word_fault && can_write && (start || (continuing && !word_sof));
    wire stream_fault = continuing && (word_sof || word_fault || !can_write);
    wire timeout = !converted_valid && age == AGE_BITS'(FRAME_TIMEOUT_CYCLES);
    wire flush = state == DISCARD || (state == RECEIVE && converted_valid);

    assign capture_start = sof && word_metadata_valid && state == WAIT_FRAME && can_write && !reset;
    assign capture_done = !reset && writer_idle &&
        (state == DISCARD || (state == RECEIVE && converted_valid && converted_good && !stream_fault));
    assign capture_good = state == RECEIVE && !writer_error;

    always_ff @(posedge clk) begin
        if (reset) begin
            state <= WAIT_FRAME;
            slot <= 0;
            receive_words <= 0;
            lines <= 0;
            age <= 0;
            capture_done_token <= 0;
            preallocation_drops <= 0;
        end else begin
            if (sof && !capture_start) preallocation_drops <= preallocation_drops + 1;
            case (state)
                WAIT_FRAME: if (start) begin
                    capture_done_token <= capture_token;
                    slot <= capture_slot;
                    lines <= LINE_BITS'(word_eol);
                    age <= 0;
                    receive_words <= !(word_eol && HEIGHT == 1);
                    state <= word_fault ? DISCARD : RECEIVE;
                end
                RECEIVE: begin
                    if (!converted_valid && !timeout) age <= age + 1;
                    if (fifo_push && word_eol) begin
                        lines <= lines + 1;
                        if (lines == LINE_BITS'(HEIGHT-1)) receive_words <= 0;
                    end
                    if (stream_fault || timeout || (converted_valid && !converted_good))
                        state <= DISCARD;
                    else if (capture_done)
                        state <= writer_error ? CLEAR_BUS_ERROR : WAIT_FRAME;
                end
                DISCARD: if (capture_done)
                    state <= writer_error ? CLEAR_BUS_ERROR : WAIT_FRAME;
                CLEAR_BUS_ERROR: if (writer_reset_done)
                    state <= WAIT_FRAME;
                default: state <= WAIT_FRAME;
            endcase
        end
    end

    xpm_fifo_sync #(
        .FIFO_MEMORY_TYPE("block"), .FIFO_WRITE_DEPTH(INPUT_DEPTH),
        .WRITE_DATA_WIDTH(34), .READ_DATA_WIDTH(34), .READ_MODE("fwft"),
        .FIFO_READ_LATENCY(0), .USE_ADV_FEATURES("0000")
    ) input_words (
        .wr_clk(clk), .rst(reset || state == DISCARD), .wr_en(fifo_push),
        .din({word_sof, word_eol, word_data}), .full(fifo_full), .wr_rst_busy(write_busy),
        .rd_en(receive_ready && !fifo_empty && !read_busy), .dout(fifo_word),
        .empty(fifo_empty), .rd_rst_busy(read_busy),
        .sleep(1'b0), .injectsbiterr(1'b0), .injectdbiterr(1'b0)
    );
    yuyv_to_i420 #(.WIDTH(WIDTH), .HEIGHT(HEIGHT), .CODED_HEIGHT(CODED_HEIGHT)) convert (
        .clk, .reset(reset || state == DISCARD), .capture_open(state == RECEIVE),
        .in_valid(!fifo_empty && !read_busy), .in_sof(fifo_word[33]), .in_eol(fifo_word[32]),
        .in_fault(1'b0), .in_data(fifo_word[31:0]), .in_ready(receive_ready),
        .pixel_valid, .pixel_ready, .pixel_plane, .pixel_x, .pixel_y, .pixel_data,
        .source_valid(converted_valid), .source_good(converted_good), .source_ready(capture_done)
    );

    wire [63:0] frame_base = CAMERA_BASE + (slot ? 64'(SLOT_STRIDE) : 64'd0);
    wire [63:0] word_address = frame_base + 64'(pixel_x) +
        (pixel_plane == 0 ? 64'(pixel_y)*Y_PITCH :
            64'(pixel_y)*C_PITCH + 64'(pixel_plane == 1 ? U_OFFSET : V_OFFSET));
    i420_write_gather #(.WRITE_GATHER_LINES(4)) store (
        .clk, .reset, .soft_reset(state == CLEAR_BUS_ERROR), .soft_reset_done(writer_reset_done),
        .write_valid(pixel_valid && state == RECEIVE), .write_flush(flush),
        .write_ready(pixel_ready), .write_idle(writer_idle), .write_error(writer_error),
        .write_address(word_address), .write_word(pixel_data),
        .awvalid, .awready, .awaddr, .awlen, .wvalid, .wready, .wdata, .wstrb, .wlast,
        .bvalid, .bready, .bresp
    );
endmodule
