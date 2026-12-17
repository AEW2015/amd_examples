// Configure Eth1's DP83867 for gigabit RGMII with a 2 ns TX clock delay.
module ku040_gigabit_phy (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME clk, ASSOCIATED_RESET reset, FREQ_HZ 125000000" *)
    input wire clk,
    input wire reset,
    output wire mdc,
    inout wire mdio
);
    function automatic [63:0] write_register(input [4:0] address, input [15:0] value);
        return {32'hffffffff, 2'b01, 2'b01, 5'd1, address, 2'b10, value};
    endfunction

    localparam int COMMAND_BITS = 6 * 64;
    localparam [COMMAND_BITS-1:0] COMMANDS = {
        write_register(13, 16'h001f),
        write_register(14, 16'h0086),
        write_register(13, 16'h401f),
        write_register(14, 16'h0073),
        write_register(9,  16'h0200),
        write_register(0,  16'h1200)
    };
    logic [6:0] divider;
    logic [8:0] bit_index;
    wire sending = bit_index < COMMAND_BITS;
    assign mdc = sending && divider[6];
    assign mdio = sending && !COMMANDS[COMMAND_BITS-1-bit_index] ? 1'b0 : 1'bz;
    always_ff @(posedge clk) begin
        if (reset) begin
            divider <= 0;
            bit_index <= 0;
        end else if (sending) begin
            divider <= divider + 1'b1;
            if (&divider) bit_index <= bit_index + 1'b1;
        end
    end
endmodule
