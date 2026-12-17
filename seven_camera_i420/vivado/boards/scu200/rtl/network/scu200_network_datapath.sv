`timescale 1ns/1ps

// Queue 0 carries the local I420 records. Queue 1 receives KU040 records at J17.
module scu200_network_datapath #(parameter int RX_WIDTH = 8) (
    input wire clk, reset, bme, init_clk, admit_command,
    input wire raw_valid, raw_last, raw_abort,
    input wire [255:0] raw_data,
    input wire [31:0] raw_frame_id,
    input wire [1:0] raw_camera,
    output wire raw_ready, raw_frame_done, raw_error, raw_transport_reset,
    input wire rx_clk, input wire [RX_WIDTH-1:0] rx_data,
    input wire rx_dv, rx_er,
    output wire mdc, phy_reset_n, mdio_low,
    output wire j17_write_clk, j17_write_en, j17_read_en,
    output wire [12:0] j17_write_addr,
    output wire [63:0] j17_write_data,
    output wire [10:0] j17_read_addr,
    input wire [255:0] j17_read_data,
    input wire [255:0] cq_data, rc_data,
    input wire [87:0] cq_user,
    input wire [42:0] rc_user,
    input wire [7:0] cq_keep,
    input wire cq_last, cq_valid, rc_valid,
    output wire cq_ready, cq_tail_owned, rc_pending,
    output wire [255:0] cc_data, rq_data,
    output wire [7:0] cc_keep, rq_keep,
    output wire [61:0] rq_user,
    output wire cc_valid, rq_last, rq_valid,
    input wire cc_ready, rq_ready
);
    localparam bit GIGABIT = RX_WIDTH == 8;
    gem1_phy_setup #(.GIGABIT(GIGABIT)) phy (.clk(init_clk), .mdc, .phy_reset_n, .mdio_low);

    wire eth_clk, sample_dv, sample_er;
    wire [RX_WIDTH-1:0] sample_data;
    if (GIGABIT) begin : gmii_input
        BUFG clock_buffer (.I(rx_clk), .O(eth_clk));
        (* IOB = "TRUE" *) logic [RX_WIDTH-1:0] data_reg;
        (* IOB = "TRUE" *) logic dv_reg, er_reg;
        always_ff @(posedge eth_clk) begin
            data_reg <= rx_data;
            dv_reg <= rx_dv;
            er_reg <= rx_er;
        end
        assign sample_data = data_reg;
        assign sample_dv = dv_reg;
        assign sample_er = er_reg;
    end else begin : mii_input
        assign eth_clk = rx_clk;
        assign sample_data = rx_data;
        assign sample_dv = rx_dv;
        assign sample_er = rx_er;
    end

    wire eth_reset, space, word_valid, commit;
    wire [6:0] offset;
    wire [63:0] words;
    wire [31:0] rx_dropped, dropped;
    ethernet_record_rx #(.RX_WIDTH(RX_WIDTH)) eth (
        .rx_clk(eth_clk), .reset(eth_reset), .rx_data(sample_data),
        .rx_dv(sample_dv), .rx_er(sample_er), .space, .word_valid,
        .commit, .offset, .word_data(words), .dropped(rx_dropped)
    );

    wire [1:0] packet_valid, packet_ready, payload_valid, payload_ready, payload_last;
    wire [1:0][255:0] dma_payload;
    wire [255:0] eth_payload = j17_read_data;
    local_camera_pcr1_tx local_raw (
        .clk, .reset, .raw_valid, .raw_last, .raw_abort, .raw_data, .raw_frame_id, .raw_camera,
        .raw_ready, .frame_done(raw_frame_done), .error(raw_error),
        .packet_valid(packet_valid[0]), .packet_ready(packet_ready[0]),
        .payload_valid(payload_valid[0]), .payload_ready(payload_ready[0]),
        .payload_last(payload_last[0]), .payload_data(dma_payload[0])
    );
    assign raw_transport_reset = reset;

    xpm_cdc_async_rst #(.DEST_SYNC_FF(3), .RST_ACTIVE_HIGH(1)) queue_reset (
        .src_arst(reset), .dest_clk(eth_clk), .dest_arst(eth_reset)
    );
    xpm_cdc_gray #(.WIDTH(32), .DEST_SYNC_FF(3), .INIT_SYNC_FF(1)) drop_cdc (
        .src_clk(eth_clk), .src_in_bin(rx_dropped), .dest_clk(clk),
        .dest_out_bin(dropped)
    );
    assign j17_write_clk = eth_clk;
    assign j17_write_data = words;
    packet_queue #(.SLOTS(64)) queue (
        .wr_clk(eth_clk), .wr_reset(eth_reset), .wr_word(word_valid),
        .wr_commit(commit), .wr_offset(offset), .wr_space(space),
        .clk, .reset, .packet_valid(packet_valid[1]), .packet_ready(packet_ready[1]),
        .payload_valid(payload_valid[1]), .payload_ready(payload_ready[1]),
        .payload_last(payload_last[1]),
        .mem_write(j17_write_en), .mem_waddr(j17_write_addr),
        .mem_read(j17_read_en), .mem_raddr(j17_read_addr)
    );
    // Set bit 7 of header byte 15 only on the first PCIe beat of a J17 record.
    logic first_beat;
    always_ff @(posedge clk) begin
        if (reset || packet_ready[1]) first_beat <= 1;
        else if (payload_valid[1] && payload_ready[1]) first_beat <= 0;
    end
    assign dma_payload[1] = {eth_payload[255:128], first_beat | eth_payload[127],
                             eth_payload[126:0]};

    wire buffer_valid, buffer_ready, completion_valid, completion_error;
    wire [63:0] buffer_address;
    ingress_dma dma (
        .clk, .reset, .packet_valid, .packet_ready, .packet_bytes({32'd1024, 32'd1024}),
        .packet_id(64'd0), .payload_valid, .payload_last, .payload_ready,
        .payload_data(dma_payload), .payload_keep(64'hffff_ffff_ffff_ffff),
        .buffer_valid(buffer_valid && admit_command), .buffer_ready, .buffer_address, .buffer_capacity(32'd1024),
        .buffer_cookie(32'd0), .completion_valid, .completion_ready(1'b1),
        .completion_source(), .completion_id(), .completion_cookie(), .completion_bytes(),
        .completion_error, .rq_data, .rq_user, .rq_keep, .rq_valid, .rq_last, .rq_ready,
        .rc_data, .rc_user, .rc_valid, .rc_pending
    );
    ring_bar control (
        .clk, .reset, .bme, .cq_data, .cq_user, .cq_keep, .cq_last, .cq_valid,
        .cq_ready, .cq_tail_owned, .cc_data, .cc_keep, .cc_valid, .cc_ready, .buffer_valid, .buffer_ready,
        .buffer_address, .completion_valid, .completion_error, .eth_dropped(dropped)
    );
endmodule
