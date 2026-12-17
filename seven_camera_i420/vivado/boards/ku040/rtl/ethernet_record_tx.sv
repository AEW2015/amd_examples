// The AXI Data FIFO must be in packet mode with >= 1024 bytes.
// It presents a complete PCR1 packet before we start an Ethernet preamble.
module ethernet_record_tx (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF PACKET, ASSOCIATED_RESET reset, FREQ_HZ 125000000" *)
    input wire clk,
    input wire reset,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 PACKET TVALID" *)
    input wire packet_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 PACKET TREADY" *)
    output wire payload_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 PACKET TDATA" *)
    input wire [7:0] payload,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 PACKET TLAST" *)
    input wire packet_last,
    output wire [3:0] eth_txd,
    output wire eth_txc, eth_ctl, eth_reset_n, sfp_tx_disable
);
    logic active;
    localparam int BODY_END = 22 + 1024;
    localparam int FRAME_BEATS = BODY_END + 4;
    localparam int GAP_BEATS = 12;
    logic [4:0] gap;
    logic [10:0] index;
    logic [31:0] crc;
    wire [31:0] fcs = ~crc;
    logic [7:0] octet;
    function automatic [31:0] crc_byte(input [31:0] prior, input [7:0] value);
        reg [31:0] shifted;
        shifted = prior ^ {24'd0, value};
        for (int i = 0; i < 8; ++i)
            shifted = (shifted >> 1) ^ (shifted[0] ? 32'hedb88320 : 32'd0);
        return shifted;
    endfunction


    assign payload_ready = active && index >= 22 && index < BODY_END;
    always @* begin
        case (index)
            0, 1, 2, 3, 4, 5, 6: octet = 8'h55;
            7: octet = 8'hd5;
            8, 9, 10, 11, 12, 13: octet = 8'hff;
            14: octet = 8'h02;
            15, 16, 17, 18: octet = 0;
            19: octet = 8'ha1;
            20: octet = 8'h88;
            21: octet = 8'hb7;
            BODY_END:     octet = fcs[7:0];
            BODY_END + 1: octet = fcs[15:8];
            BODY_END + 2: octet = fcs[23:16];
            BODY_END + 3: octet = fcs[31:24];
            default: octet = payload;
        endcase

    end

    always_ff @(posedge clk) begin
        if (reset) begin
            active <= 0;
            gap <= GAP_BEATS;
            index <= 0;
            crc <= '1;
        end else if (!active) begin
            if (gap != 0) gap <= gap - 1'b1;
            if (gap == 0 && packet_valid) begin
                index <= 0;
                crc <= '1;
                active <= 1;
            end
        end else begin
            if (index >= 8 && index < BODY_END)
                crc <= crc_byte(crc, octet);
            index <= index + 1'b1;
            if (index == FRAME_BEATS-1) begin
                active <= 0;
                gap <= GAP_BEATS;
            end
        end
    end

    assign eth_reset_n = 1'b1;
    assign sfp_tx_disable = 1'b1;
    for (genvar i = 0; i < 4; ++i) begin : rgmii_data
        ODDRE1 txd (.C(clk), .D1(octet[i]), .D2(octet[i+4]), .SR(1'b0), .Q(eth_txd[i]));
    end
    ODDRE1 ctl (.C(clk), .D1(active), .D2(active), .SR(1'b0), .Q(eth_ctl));
    ODDRE1 txc (.C(clk), .D1(1'b1), .D2(1'b0), .SR(1'b0), .Q(eth_txc));

`ifndef SYNTHESIS
    always @(posedge clk)
        if (!reset && payload_ready && (!packet_valid || packet_last != (index == BODY_END - 1)))
            $fatal(1, "Invalid packet boundary or Ethernet FIFO underflow");
`endif
endmodule
