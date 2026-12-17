`timescale 1ns/1ps

// Controller for power-of-two 1 KiB record slots. Index advancement publishes
// the whole packet after validation. The RAM has 64-bit writes and one-cycle
// 256-bit reads. Both resets must derive from the same event.
module packet_queue #(
    parameter int SLOTS = 8,
    localparam int INDEX_BITS = $clog2(SLOTS)
) (
    input logic wr_clk, wr_reset,
    input logic wr_word, wr_commit,
    input logic [6:0] wr_offset,
    output logic wr_space,

    input logic clk, reset,
    output logic packet_valid,
    input logic packet_ready,
    output logic payload_valid, payload_last,
    input logic payload_ready,
    output wire mem_write, mem_read,
    output wire [INDEX_BITS+6:0] mem_waddr,
    output wire [INDEX_BITS+4:0] mem_raddr
);
    if (SLOTS < 2 || (SLOTS & (SLOTS - 1)) != 0)
        initial $fatal(1, "Packet queue needs a power-of-two slot count");
    logic [INDEX_BITS:0] write_index, read_index;
    logic [INDEX_BITS:0] synced_write, synced_read;
    wire [INDEX_BITS:0] next_write = write_index + 1'b1;
    wire [INDEX_BITS:0] next_read = read_index + 1'b1;
    logic streaming;
    logic [4:0] beat;
    assign mem_read = (packet_valid && packet_ready) ||
                 (payload_valid && payload_ready && !payload_last);

    xpm_cdc_gray #(.WIDTH(INDEX_BITS + 1), .DEST_SYNC_FF(3), .INIT_SYNC_FF(1)) write_pointer (
        .src_clk(wr_clk), .src_in_bin(write_index),
        .dest_clk(clk), .dest_out_bin(synced_write)
    );
    xpm_cdc_gray #(.WIDTH(INDEX_BITS + 1), .DEST_SYNC_FF(3), .INIT_SYNC_FF(1)) read_pointer (
        .src_clk(clk), .src_in_bin(read_index),
        .dest_clk(wr_clk), .dest_out_bin(synced_read)
    );

    assign wr_space = !wr_reset && write_index != {!synced_read[INDEX_BITS], synced_read[INDEX_BITS-1:0]};
    assign packet_valid = !reset && !streaming && read_index != synced_write;
    assign payload_valid = !reset && streaming;
    assign payload_last = beat == 31;
    assign mem_write = wr_word && wr_space;
    assign mem_waddr = {write_index[INDEX_BITS-1:0], wr_offset};
    assign mem_raddr = {read_index[INDEX_BITS-1:0], streaming ? beat + 5'd1 : 5'd0};

    always_ff @(posedge wr_clk or posedge wr_reset)
        if (wr_reset) write_index <= 0;
        else if (wr_commit && wr_space) write_index <= next_write;

    always_ff @(posedge clk or posedge reset)
        if (reset) begin
            read_index <= 0;
            streaming <= 0;
            beat <= 0;
        end else if (packet_valid && packet_ready) begin
            streaming <= 1;
            beat <= 0;
        end else if (payload_valid && payload_ready) begin
            beat <= beat + 1'b1;
            if (payload_last) begin
                streaming <= 0;
                read_index <= next_read;
            end
        end
endmodule
