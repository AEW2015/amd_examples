`timescale 1ns/1ps

// Receive a fixed PCR1 record with bench EtherType 0x88b7 over MII or GMII.
module ethernet_record_rx #(parameter int RX_WIDTH = 4) (
    input logic rx_clk, reset,
    input logic [RX_WIDTH-1:0] rx_data,
    input logic rx_dv, rx_er, space,
    output logic word_valid, commit,
    output logic [6:0] offset,
    output logic [63:0] word_data,
    output logic [31:0] dropped
);
    localparam [10:0] RECORD_START = 11'd22;
    localparam [10:0] RECORD_END = RECORD_START + 11'd1024;
    localparam [10:0] FRAME_END = RECORD_END + 11'd4;
    localparam bit GIGABIT = RX_WIDTH == 8;
    logic was_dv, half, bad, accepted, candidate;
    logic [3:0] low;
    logic [10:0] count;
    logic [55:0] previous;
    logic [31:0] crc;
    wire [7:0] octet = GIGABIT ? 8'(rx_data) : {rx_data[3:0], low};
    wire byte_valid = GIGABIT || half;
    wire [10:0] record_offset = count - RECORD_START;
    wire in_record = count >= RECORD_START && count < RECORD_END;

    function automatic [31:0] crc_byte(input [31:0] prior, input [7:0] value);
        reg [31:0] shifted;
        shifted = prior ^ {24'd0, value};
        for (int i = 0; i < 8; ++i)
            shifted = (shifted >> 1) ^ (shifted[0] ? 32'hedb88320 : 32'd0);
        return shifted;
    endfunction

    assign word_valid = !reset && accepted && !bad && rx_dv && byte_valid && in_record &&
                        record_offset[2:0] == 7;
    assign offset = record_offset[9:3];
    assign word_data = {octet, previous};
    assign commit = !reset && was_dv && !rx_dv && accepted && candidate &&
                    !bad && !half && !rx_er && count == FRAME_END && crc == 32'hdebb20e3;

    always_ff @(posedge rx_clk) begin
        if (reset) begin
            was_dv <= 0;
            half <= 0;
            bad <= 0;
            accepted <= 0;
            candidate <= 0;
            count <= 0;
            dropped <= 0;
        end else begin
            was_dv <= rx_dv;
            if (rx_dv) begin
                if (!was_dv) begin
                    half <= !GIGABIT;
                    low <= rx_data[3:0];
                    count <= GIGABIT ? (octet == 8'hd5 ? 8 : 1) : 0;
                    crc <= '1;
                    bad <= rx_er || (GIGABIT && octet != 8'h55 && octet != 8'hd5);
                    accepted <= space;
                    candidate <= 0;
                end else if (!byte_valid) begin
                    half <= 1;
                    low <= rx_data[3:0];
                    if (rx_er) bad <= 1;
                end else begin
                    half <= 0;
                    if (GIGABIT && count < 8 && octet == 8'hd5) count <= 8;
                    else if (GIGABIT && count == 7) count <= 7;
                    else if (count < FRAME_END) count <= count + 1'b1;
                    else bad <= 1;
                    if (rx_er || (GIGABIT && count < 8 && octet != 8'h55 && octet != 8'hd5) ||
                        (!GIGABIT && count < 7 && octet != 8'h55) ||
                        (!GIGABIT && count == 7 && octet != 8'hd5) ||
                        (count == 20 && octet != 8'h88) ||
                        (count == 22 && octet != 8'h50) ||
                        (count == 23 && octet != 8'h43) ||
                        (count == 24 && octet != 8'h52) ||
                        (count == 25 && octet != 8'h31)) bad <= 1;
                    if (count == 21 && !bad && octet == 8'hb7) candidate <= 1;
                    if (count >= 8) crc <= crc_byte(crc, octet);
                    if (in_record) previous <= {octet, previous[55:8]};
                end
            end else if (was_dv && candidate && !commit) begin
                dropped <= dropped + 1'b1;
            end
        end
    end
endmodule

module gem1_phy_setup #(parameter bit GIGABIT = 0) (
    input logic clk,
    output wire mdc, phy_reset_n,
    output wire mdio_low
);
    localparam [127:0] MDIO_COMMANDS = {
        32'hffffffff, 2'b01, 2'b01, 5'd1, 5'd9, 2'b10, (GIGABIT ? 16'h0200 : 16'h0000),
        32'hffffffff, 2'b01, 2'b01, 5'd1, 5'd0, 2'b10, 16'h1200
    };
    reg [6:0] divider = 0;
    reg [7:0] bit_index = 0;
    assign phy_reset_n = 1'b1;
    assign mdc = bit_index < 128 && divider[6];
    assign mdio_low = bit_index < 128 && !MDIO_COMMANDS[127-bit_index[6:0]];
    always @(posedge clk) if (bit_index < 128) begin
        divider <= divider + 1'b1;
        if (&divider) bit_index <= bit_index + 1'b1;
    end
endmodule
