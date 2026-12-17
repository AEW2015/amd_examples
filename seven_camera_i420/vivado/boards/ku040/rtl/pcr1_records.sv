// KU040 mosaic source ID 0. Offset and length count only valid I420 bytes.
// One AXI packet is one 1 KiB Ethernet payload, including any tail padding.
module pcr1_records (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF I420:PACKET, ASSOCIATED_RESET reset, FREQ_HZ 125000000" *)
    input wire clk,
    input wire reset,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 I420 TVALID" *)
    input wire in_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 I420 TREADY" *)
    output wire in_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 I420 TDATA" *)
    input wire [7:0] in_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 I420 TLAST" *)
    input wire in_last,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 PACKET TVALID" *)
    output wire out_valid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 PACKET TREADY" *)
    input wire out_ready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 PACKET TDATA" *)
    output wire [7:0] out_data,
    (* X_INTERFACE_INFO = "xilinx.com:interface:axis:1.0 PACKET TLAST" *)
    output wire out_last
);
    localparam int FRAME_BYTES = 1920 * 1088 * 3 / 2;
    logic [31:0] frame_id, offset;
    logic [9:0] position;
    wire final_record = offset == (FRAME_BYTES - 1) / 1008 * 1008;
    wire [15:0] length = final_record ? 16'((FRAME_BYTES - 1) % 1008 + 1) : 16'd1008;
    wire [127:0] header = {15'd0,final_record,length,offset,frame_id,32'h31524350};
    wire padding = position >= 16 + length;
    assign in_ready = !reset && position >= 16 && !padding && out_ready;
    assign out_valid = !reset && (in_valid || padding);
    assign out_data = position < 16 ? header[position[3:0]*8+:8] : (padding ? 8'h00 : in_data);
    assign out_last = position == 1023;
    always_ff @(posedge clk) begin
        if (reset) begin
            position <= 0;
            offset <= 0;
            frame_id <= 0;
        end else if (out_valid && out_ready) begin
            position <= position + 1'b1;
            if (out_last) begin
                offset <= final_record ? 0 : offset + 1008;
                if (final_record) frame_id <= frame_id + 1'b1;
            end
        end
    end

`ifndef SYNTHESIS
    always @(posedge clk)
        if (in_valid && in_ready && in_last != (final_record && position == length + 15))
            $fatal(1, "Wrong I420 frame length");
`endif
endmodule
