`timescale 1ns/1ps

// Convert 256-bit I420 beats to 1 KiB PCR1 records in the PCIe clock domain.
// Each record holds two header words and 126 payload words of 64 bits each.
module i420_pcr1_packer #(
    parameter int FRAME_BYTES = 3133440
) (
    input logic clk, reset,
    input logic in_valid, in_last,
    input logic [255:0] in_data,
    input logic [31:0] in_frame_id,
    input logic [1:0] in_camera,
    output logic in_ready,
    output logic tx_valid,
    input logic tx_ready,
    output logic [63:0] tx_data,
    output logic frame_done, error
);
    localparam int CHUNK = 1008;
    typedef enum logic [2:0] {WAIT_FRAME, HEADER0, HEADER1, BODY, INTER_RECORD, FAILED} state_t;
    state_t state;
    logic [31:0] frame_id, offset;
    logic [1:0] camera;
    logic [1:0] lane;
    logic [6:0] body_word;
    logic frame_pending;

    wire [31:0] remaining = FRAME_BYTES - offset;
    wire end_of_frame = remaining <= CHUNK;
    wire [15:0] chunk_bytes = end_of_frame ? 16'(remaining) : 16'(CHUNK);
    wire padding = {6'b0, body_word, 3'b0} >= chunk_bytes;
    wire fire = tx_valid && tx_ready;
    wire last_input = end_of_frame && {6'b0, body_word, 3'b0} == chunk_bytes - 16'd8;

    assign tx_valid = !reset &&
                      ((state == HEADER0 || state == HEADER1) ||
                       (state == BODY && (padding || in_valid)));
    assign in_ready = state == BODY && fire && !padding && lane == 3;

    always_comb case (state)
        HEADER0: tx_data = {frame_id, 32'h31524350};
        HEADER1: tx_data = {6'd0, camera, 7'd0, end_of_frame, chunk_bytes, offset};
        BODY:    tx_data = padding ? 64'd0 : in_data[64*lane +: 64];
        default: tx_data = 0;
    endcase

    initial if (FRAME_BYTES <= 0 || FRAME_BYTES % 32 != 0)
        $fatal(1, "I420 source must have a positive 256-bit-aligned frame size");

    always_ff @(posedge clk) begin
        if (reset) begin
            state <= WAIT_FRAME;
            frame_done <= 0;
            frame_pending <= 0;
            error <= 0;
            lane <= 0;
            offset <= 0;
            camera <= 0;
        end else begin
            frame_done <= 0;
            case (state)
                WAIT_FRAME: if (in_valid) begin
                    if (in_camera == 0) begin
                        error <= 1;
                        state <= FAILED;
                    end else begin
                        frame_id <= in_frame_id;
                        camera <= in_camera;
                        offset <= 0;
                        lane <= 0;
                        frame_pending <= 1;
                        state <= HEADER0;
                    end
                end
                HEADER0: if (fire) state <= HEADER1;
                HEADER1: if (fire) begin
                    body_word <= 0;
                    state <= BODY;
                end
                BODY: if (fire) begin
                    if (!padding) lane <= lane + 1'b1;
                    body_word <= body_word + 1'b1;
                    if (body_word == 125) begin
                        if (end_of_frame) begin
                            frame_done <= 1;
                            frame_pending <= 0;
                        end else offset <= offset + CHUNK;
                        state <= INTER_RECORD;
                    end
                    if (in_ready && (in_last != last_input || in_frame_id != frame_id ||
                                     in_camera != camera)) begin
                        error <= 1;
                        frame_done <= 0;
                        state <= FAILED;
                    end
                end
                INTER_RECORD: state <= frame_pending ? HEADER0 : WAIT_FRAME;
                FAILED: ;
                default: state <= FAILED;
            endcase
        end
    end
endmodule
