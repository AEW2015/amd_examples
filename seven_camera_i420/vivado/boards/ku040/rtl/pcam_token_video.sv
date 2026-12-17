// Gate the parser's pixel pairs into AXI4-Stream video. A frame verdict is
// available only after the receiver reports its final CRC and frame end.
module pcam_token_video #(
    parameter int WIDTH = 1296,
    parameter int HEIGHT = 972
) (
    input logic clk, reset, frame_open,
    input logic token_valid,
    output logic token_ready,
    input logic [31:0] token,
    output logic raw_valid, raw_sof, raw_eol,
    input logic raw_ready,
    output logic [15:0] raw_pair,
    output logic verdict_valid, verdict_good,
    input logic verdict_ready,
    output logic fault
);
    typedef enum logic [1:0] {SEEK, FRAME, VERDICT} state_t;
    state_t state;
    logic [10:0] pair_index, row;
    wire [2:0] kind = token[18:16];
    wire active_pixel = state == FRAME && kind == 0 && row < HEIGHT && pair_index < WIDTH/2;
    wire fire = token_valid && token_ready;

    assign raw_pair = token[15:0];
    assign raw_valid = !reset && token_valid && active_pixel && !fault;
    assign raw_sof = row == 0 && pair_index == 0;
    assign raw_eol = pair_index == WIDTH/2 - 1;
    assign verdict_valid = state == VERDICT;
    assign verdict_good = !fault;
    assign token_ready = !reset && state != VERDICT && (!active_pixel || fault || raw_ready);

    always_ff @(posedge clk) begin
        if (reset) begin
            state <= SEEK;
            pair_index <= 0;
            row <= 0;
            fault <= 0;
        end else case (state)
            SEEK: if (fire && kind == 1 && frame_open) begin
                pair_index <= 0;
                row <= 0;
                fault <= 0;
                state <= FRAME;
            end
            FRAME: if (fire) begin
                case (kind)
                    0: if (active_pixel) pair_index <= pair_index + 1'b1;
                       else fault <= 1;
                    3: begin
                        if (pair_index != WIDTH/2 || row >= HEIGHT || token[0]) fault <= 1;
                        row <= row + 1'b1;
                        pair_index <= 0;
                    end
                    2: begin
                        if (row != HEIGHT || pair_index != 0) fault <= 1;
                        state <= VERDICT;
                    end
                    default: fault <= 1;
                endcase
            end
            VERDICT: if (verdict_ready) state <= SEEK;
            default: state <= SEEK;
        endcase
    end
endmodule
