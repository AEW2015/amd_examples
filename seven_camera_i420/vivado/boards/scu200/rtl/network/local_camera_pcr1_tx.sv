`timescale 1ns/1ps

// Feed local I420 frames into the same record DMA ring as the J17 receiver.
// All ports are synchronous to clk. Camera tags 1, 2 and 3 identify J31, J26 and DVP.
module local_camera_pcr1_tx #(
    parameter int FRAME_BYTES = 3133440
) (
    input wire clk, reset,
    input wire raw_valid, raw_last, raw_abort,
    input wire [255:0] raw_data,
    input wire [31:0] raw_frame_id,
    input wire [1:0] raw_camera,
    output wire raw_ready, frame_done, error,
    output wire packet_valid, payload_valid, payload_last,
    input wire packet_ready, payload_ready,
    output logic [255:0] payload_data
);
    wire word_valid, word_space;
    wire [63:0] word_data;
    logic [6:0] word_index;
    wire packer_reset = reset || raw_abort;
    wire write_word = word_valid && word_space;

    i420_pcr1_packer #(.FRAME_BYTES(FRAME_BYTES)) packer (
        .clk, .reset(packer_reset),
        .in_valid(raw_valid), .in_last(raw_last), .in_data(raw_data),
        .in_frame_id(raw_frame_id), .in_camera(raw_camera), .in_ready(raw_ready),
        .tx_valid(word_valid), .tx_ready(word_space), .tx_data(word_data), .frame_done, .error
    );
    always_ff @(posedge clk) begin
        if (packer_reset) word_index <= 0;
        else if (write_word) word_index <= word_index + 1'b1;
    end
    // The smaller local queue uses the PCIe clock on both sides.
    wire mem_write, mem_read;
    wire [9:0] mem_waddr;
    wire [7:0] mem_raddr;
    packet_queue #(.SLOTS(8)) queue (
        .wr_clk(clk), .wr_reset(reset), .wr_word(write_word), .wr_commit(write_word && &word_index),
        .wr_offset(word_index), .wr_space(word_space),
        .clk, .reset, .packet_valid, .packet_ready, .payload_valid, .payload_last,
        .payload_ready, .mem_write, .mem_read, .mem_waddr, .mem_raddr
    );
    for (genvar lane = 0; lane < 4; ++lane) begin : banks
        (* ram_style = "block" *) logic [63:0] words [0:255];
        always_ff @(posedge clk) begin
            if (mem_write && mem_waddr[1:0] == 2'(lane))
                words[mem_waddr[9:2]] <= word_data;
            if (mem_read) payload_data[64*lane +: 64] <= words[mem_raddr];
        end
    end
endmodule
