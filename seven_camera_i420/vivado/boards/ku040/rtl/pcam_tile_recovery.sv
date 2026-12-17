// Watch completed tile publications, which the CSI receiver's counters do not observe.
module pcam_tile_recovery #(
    parameter int FRAME_TIMEOUT = 25000000,
    parameter int RESET_CLOCKS = 1024
) (
    input logic clk, reset, powered, published,
    output logic recover
);
    localparam int TIMEOUT_WIDTH = $clog2(FRAME_TIMEOUT + 1);
    localparam int RESET_WIDTH = $clog2(RESET_CLOCKS + 1);
    logic [TIMEOUT_WIDTH-1:0] age;
    logic [RESET_WIDTH-1:0] remaining;

    always_ff @(posedge clk) begin
        if (reset || !powered) begin
            age <= 0;
            remaining <= 0;
            recover <= 0;
        end else if (recover) begin
            remaining <= remaining - 1'b1;
            if (remaining == 1) recover <= 0;
        end else if (published) begin
            age <= 0;
        end else if (age == TIMEOUT_WIDTH'(FRAME_TIMEOUT - 1)) begin
            age <= 0;
            remaining <= RESET_WIDTH'(RESET_CLOCKS);
            recover <= 1;
        end else begin
            age <= age + 1'b1;
        end
    end
endmodule
