`timescale 1ns/1ps

// Both inputs offer complete packets from receive buffers in the PCIe clock domain.
// The source holds its descriptor until accepted, followed by contiguous byte beats.
module ingress_dma (
    input  logic clk, reset,

    input  logic [1:0] packet_valid,
    output logic [1:0] packet_ready,
    input  logic [1:0][31:0] packet_bytes,
    input  logic [1:0][31:0] packet_id,
    input  logic [1:0] payload_valid, payload_last,
    output logic [1:0] payload_ready,
    input  logic [1:0][255:0] payload_data,
    input  logic [1:0][31:0] payload_keep,

    // Buffers are 32-byte aligned. Capacity includes the padding of the last write.
    input  logic buffer_valid,
    output logic buffer_ready,
    input  logic [63:0] buffer_address,
    input  logic [31:0] buffer_capacity, buffer_cookie,

    output logic completion_valid,
    input  logic completion_ready,
    output logic completion_source,
    output logic [31:0] completion_id, completion_cookie, completion_bytes,
    output logic completion_error,

    output logic [255:0] rq_data,
    output logic [61:0] rq_user,
    output logic [7:0] rq_keep,
    output logic rq_valid, rq_last,
    input  logic rq_ready,
    input  logic [255:0] rc_data,
    input  logic [42:0] rc_user,
    input  logic rc_valid,
    output logic rc_pending
);
    logic active, owner, prefer_one, source_finished;
    logic command_ready, write_ready, result_valid, result_error;
    logic [31:0] transferred_bytes;
    logic [1:0] eligible;
    logic selected;
    logic offer;
    logic take_command;

    for (genvar i = 0; i < 2; i++) begin : check_packet
        wire [32:0] rounded_bytes = ({1'b0, packet_bytes[i]} + 33'd31) & ~33'd31;
        wire [64:0] last_address = {1'b0, buffer_address} + {32'd0, rounded_bytes} - 65'd1;
        assign eligible[i] = packet_valid[i] && packet_bytes[i] != 0 &&
                             rounded_bytes <= {1'b0, buffer_capacity} && !last_address[64];
    end

    assign selected = eligible[1] && (!eligible[0] || prefer_one);
    assign offer = !active && buffer_valid && buffer_address[4:0] == 0 && (|eligible);
    assign take_command = offer && command_ready;
    assign buffer_ready = take_command;
    assign packet_ready = (take_command ? (selected ? 2'b10 : 2'b01) : 2'b00);

    // On a malformed transfer the requester can finish before the ingress packet
    // ends. Discard its remaining beats before granting that lane another command.
    always_comb begin
        payload_ready = 2'b00;
        if (active && !source_finished)
            payload_ready[owner] = write_ready || (result_valid && result_error);
    end

    assign completion_valid = active && source_finished && result_valid;
    assign completion_source = owner;
    assign completion_bytes = transferred_bytes;
    assign completion_error = result_error;
    always_ff @(posedge clk) begin
        if (reset) begin
            active <= 0;
            owner <= 0;
            prefer_one <= 0;
            source_finished <= 0;
            completion_id <= 0;
            completion_cookie <= 0;
        end else if (take_command) begin
            active <= 1;
            owner <= selected;
            prefer_one <= !selected;
            source_finished <= 0;
            completion_id <= packet_id[selected];
            completion_cookie <= buffer_cookie;
        end else if (active) begin
            if (payload_ready[owner] && payload_valid[owner] && payload_last[owner])
                source_finished <= 1;
            if (completion_valid && completion_ready)
                active <= 0;
        end
    end

    pcie_packet_dma_rx128 dma (
        .clk, .rst(reset), .command_valid(offer),
        .command_ready, .command_address(buffer_address), .command_bytes(packet_bytes[selected]),
        .result_valid, .result_ready(completion_valid && completion_ready),
        .result_error, .transferred_bytes,
        .write_valid(active && !source_finished && payload_valid[owner]), .write_ready,
        .write_data(payload_data[owner]), .write_keep(payload_keep[owner]),
        .write_last(payload_last[owner]),
        .rq_data, .rq_user, .rq_keep, .rq_valid, .rq_last, .rq_ready,
        .rc_data, .rc_user, .rc_valid, .rc_pending
    );
endmodule
