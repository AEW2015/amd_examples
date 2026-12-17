`timescale 1ns/1ps

module ring_bar (
    input logic clk, reset, bme,
    input logic [255:0] cq_data,
    input logic [87:0] cq_user,
    input logic [7:0] cq_keep,
    input logic cq_last, cq_valid,
    output logic cq_ready, cq_tail_owned,
    output logic [255:0] cc_data,
    output logic [7:0] cc_keep,
    output logic cc_valid,
    input logic cc_ready,
    output logic buffer_valid,
    input logic buffer_ready,
    output logic [63:0] buffer_address,
    input logic completion_valid, completion_error,
    input logic [31:0] eth_dropped
);
    localparam int RING_SLOTS = 4096;
    localparam int SLOT_BITS = $clog2(RING_SLOTS);
    localparam [31:0] SIGNATURE = 32'h53434e01;
    logic cq_head, enabled, busy, fault;
    logic [63:0] base;
    logic [31:0] producer, consumer;
    logic [31:0] readback;
    wire bar0 = cq_data[114:104] == 0 && cq_data[16:9] == 0;
    wire [6:0] address = cq_data[8:2];
    wire accept = cq_valid && cq_ready;
    wire one_dword = cq_data[74:64] == 11'd1 && cq_user[3:0] == 4'hf;
    wire write = accept && cq_head && cq_last && bar0 && one_dword &&
                 cq_data[78:75] == 4'd1 && cq_keep == 8'h1f;
    wire read = accept && cq_head && cq_data[78:75] == 4'd0;
    wire valid_read = cq_last && bar0 && one_dword;
    wire [31:0] value = cq_data[159:128];
    wire [31:0] used = producer - consumer;
    wire [31:0] release_count = value - consumer;

    assign buffer_valid = !reset && bme && enabled && !fault && !busy && used < RING_SLOTS;
    assign buffer_address = base + (64'(producer[SLOT_BITS-1:0]) << 10);

    always_comb case (address)
        0: readback = SIGNATURE;
        1: readback = {28'd0, bme, fault, busy, enabled};
        2: readback = base[31:0];
        3: readback = base[63:32];
        4: readback = producer;
        5: readback = consumer;
        // Preserve the host register offsets. Unused diagnostic slots read zero.
        7: readback = eth_dropped;
        10: readback = RING_SLOTS;
        default: readback = 0;
    endcase

    always_ff @(posedge clk) begin
        if (reset) begin
            enabled <= 0;
            busy <= 0;
            fault <= 0;
            base <= 0;
            producer <= 0;
            consumer <= 0;
        end else begin
            if (write) case (address)
                1: if (!value[0]) enabled <= 0;
                   else if (!busy && !enabled && base != 0 && base[9:0] == 0 &&
                            base <= 64'hffff_ffff_ffff_ffff - (RING_SLOTS * 64'd1024 - 1)) begin
                       enabled <= 1;
                       fault <= 0;
                       producer <= 0;
                       consumer <= 0;
                   end
                2: if (!enabled && !busy) base[31:0] <= value;
                3: if (!enabled && !busy) base[63:32] <= value;
                5: if (release_count <= used) consumer <= value;
                default: ;
            endcase
            if (buffer_valid && buffer_ready) busy <= 1;
            if (completion_valid) begin
                busy <= 0;
                if (completion_error) fault <= 1;
                else producer <= producer + 1'b1;
            end
        end
    end

    assign cq_tail_owned = !cq_head;
    assign cq_ready = !cc_valid || cc_ready;
    assign cc_keep = cc_data[42:32] == 11'd1 ? 8'h0f : 8'h07;
    always_ff @(posedge clk) begin
        if (reset) begin
            cc_valid <= 0;
            cq_head <= 1;
        end else begin
            if (accept) cq_head <= cq_last;
            if (cc_ready) cc_valid <= 0;
            if (read) begin
                cc_valid <= 1;
                cc_data <= 0;
                cc_data[6:0] <= cq_data[6:0];
                cc_data[9:8] <= cq_data[1:0];
                cc_data[28:16] <= valid_read ? 13'd4 : 13'd0;
                cc_data[42:32] <= valid_read ? 11'd1 : 11'd0;
                cc_data[31] <= cq_data[79];
                cc_data[47] <= cq_data[127];
                cc_data[45:43] <= valid_read ? 3'd0 : 3'd1;
                cc_data[63:48] <= cq_data[95:80];
                cc_data[71:64] <= cq_data[103:96];
                cc_data[91:89] <= cq_data[123:121];
                cc_data[94:92] <= cq_data[126:124];
                cc_data[127:96] <= readback;
            end
        end
    end
endmodule
