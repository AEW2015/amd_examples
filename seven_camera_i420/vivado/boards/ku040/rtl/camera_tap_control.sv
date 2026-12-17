// Hold the VIO setting through a handshake into the sensor's byte clock.
module camera_tap_control (
    input logic clk, reset, byte_clk,
    input wire [17:0] tap_settings,
    input wire tap_strobe,
    output wire [17:0] sample_taps,
    output wire load_taps
);
    wire tap_ack;
    logic previous_strobe, send_taps;


    always_ff @(posedge clk) begin
        if (reset) begin
            previous_strobe <= 0;
            send_taps <= 0;
        end else begin
            previous_strobe <= tap_strobe;
            if (tap_ack) send_taps <= 0;
            else if (tap_strobe && !previous_strobe) send_taps <= 1;
        end
    end
    xpm_cdc_handshake #(.WIDTH(18), .DEST_EXT_HSK(0), .DEST_SYNC_FF(3), .SRC_SYNC_FF(3), .INIT_SYNC_FF(1)) taps_cdc (
        .src_clk(clk), .src_in(tap_settings), .src_send(send_taps), .src_rcv(tap_ack),
        .dest_clk(byte_clk), .dest_out(sample_taps), .dest_req(load_taps), .dest_ack(1'b0)
    );
endmodule
