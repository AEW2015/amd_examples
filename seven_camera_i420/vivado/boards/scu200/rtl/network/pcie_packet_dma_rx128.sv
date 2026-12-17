`timescale 1ns/1ps

// Camera-to-host DMA. Read back one dword from the last posted write
// before allowing the host-visible producer counter to advance.
// Host buffers are 32-byte aligned and owned through the rounded-up length.
module pcie_packet_dma_rx128 (
    input logic clk, rst,
    input logic command_valid,
    output logic command_ready,
    input logic [63:0] command_address,
    input logic [31:0] command_bytes,
    output logic result_valid,
    input logic result_ready,
    output logic result_error,
    output logic [31:0] transferred_bytes,

    input logic write_valid,
    output logic write_ready,
    input logic [255:0] write_data,
    input logic [31:0] write_keep,
    input logic write_last,

    output logic [255:0] rq_data,
    output logic [61:0] rq_user,
    output logic [7:0] rq_keep,
    output logic rq_valid, rq_last,
    input logic rq_ready,
    input logic [255:0] rc_data,
    input logic [42:0] rc_user,
    input logic rc_valid,
    output logic rc_pending
);
    typedef enum logic [2:0] {
        IDLE, CAPTURE_WRITE, WRITE_HEAD, WRITE_TAIL, FENCE, FENCE_REPLY, COMPLETE
    } phase_t;
    phase_t phase;
    logic [63:0] address;
    logic [31:0] remaining;
    logic [255:0] payload;
    wire [31:0] byte_count = remaining > 32 ? 32 : remaining;
    wire [31:0] expected_keep = remaining > 31 ? '1 : (32'd1 << remaining[4:0]) - 1;
    wire request_fire = rq_valid && rq_ready;
    wire [64:0] last_block = {1'b0, command_address} +
                             (({33'b0, command_bytes} - 65'd1) & ~65'd31);
    wire head_good = rc_user[32] && !rc_user[33] && !rc_user[42] &&
                     rc_data[15:12] == 0 && rc_data[45:43] == 0 &&
                     rc_data[11:0] == address[11:0] &&
                     rc_data[30];
    wire fence_good = head_good && rc_user[34] && rc_data[42:32] == 11'd1 &&
                      rc_user[37:35] == 3'd3 && rc_user[31:0] == 32'h0000f000 &&
                      rc_data[127:96] == payload[31:0];

    assign command_ready = phase == IDLE && !rst;
    assign write_ready = phase == CAPTURE_WRITE && !rst;
    assign result_valid = phase == COMPLETE && !rst;
    // Recovery must wait for an outstanding fence completion.
    assign rc_pending = phase == FENCE_REPLY;

    always_comb begin
        rq_data = 0;
        rq_user = 0;
        rq_keep = 8'h0f;
        rq_valid = phase == FENCE || phase == WRITE_HEAD || phase == WRITE_TAIL;
        rq_last = phase != WRITE_HEAD;
        if (phase == WRITE_TAIL) begin
            rq_data[127:0] = payload[255:128];
        end else begin
            rq_data[63:2] = address[63:2];
            rq_data[74:64] = phase == FENCE ? 11'd1 : 11'd8;
            rq_user[7:0] = phase == FENCE ? 8'h0f : 8'hff;
            if (phase == WRITE_HEAD) begin
                rq_data[78:75] = 4'd1;
                rq_data[255:128] = payload[127:0];
                rq_keep = 8'hff;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            phase <= IDLE;
            transferred_bytes <= 0;
            result_error <= 0;
        end else begin
            case (phase)
                IDLE: if (command_valid && command_ready) begin
                    transferred_bytes <= 0;
                    result_error <= 0;
                    address <= command_address;
                    remaining <= command_bytes;
                    if (command_bytes == 0 || command_address[4:0] != 0 || last_block[64]) begin
                        phase <= COMPLETE;
                        result_error <= 1;
                    end else phase <= CAPTURE_WRITE;
                end
                CAPTURE_WRITE: if (write_valid && write_ready) begin
                    if (write_keep != expected_keep || write_last != (remaining <= 32)) begin
                        result_error <= 1;
                        if (transferred_bytes == 0) phase <= COMPLETE;
                        else begin
                            address <= address - 32;
                            phase <= FENCE;
                        end
                    end else begin
                        for (int b=0; b<32; ++b)
                            payload[8*b +: 8] <= write_keep[b] ? write_data[8*b +: 8] : 8'd0;
                        phase <= WRITE_HEAD;
                    end
                end
                WRITE_HEAD: if (request_fire) phase <= WRITE_TAIL;
                WRITE_TAIL: if (request_fire) begin
                    transferred_bytes <= transferred_bytes + byte_count;
                    if (remaining <= 32) phase <= FENCE;
                    else begin
                        remaining <= remaining - 32;
                        address <= address + 32;
                        phase <= CAPTURE_WRITE;
                    end
                end
                FENCE: if (request_fire) phase <= FENCE_REPLY;
                FENCE_REPLY: if (rc_valid && (rc_user[34] || rc_user[38])) begin
                    if (!fence_good) result_error <= 1;
                    phase <= COMPLETE;
                end
                COMPLETE: if (result_ready) phase <= IDLE;
                default: phase <= IDLE;
            endcase
        end
    end
endmodule
