`timescale 1ns/1ps

// Convert the camera's Y0 Cb Y1 Cr words to the coordinate-tagged planar
// I420 words. Pad to 1088 rows for the packed PCIe preview.
module yuyv_to_i420 #(
    parameter int WIDTH = 1920,
    parameter int HEIGHT = 1080,
    parameter int CODED_HEIGHT = 1088
) (
    input  logic clk, reset,
    input  logic capture_open,
    input  logic in_valid, in_sof, in_eol, in_fault,
    input  logic [31:0] in_data,
    output logic in_ready,
    output logic pixel_valid,
    input  logic pixel_ready,
    output logic [1:0] pixel_plane,
    output logic [10:0] pixel_x, pixel_y,
    output logic [31:0] pixel_data,
    output logic source_valid, source_good,
    input  logic source_ready
);
    localparam int PAIRS = WIDTH / 2;
    localparam int PAIR_BITS = $clog2(PAIRS);
    typedef enum logic [2:0] {START, INPUT_WORD, SEND_WORDS, PAD, FRAME_DONE} state_t;
    state_t state;

    logic [PAIR_BITS-1:0] pair_index;
    logic [10:0] row;
    // Read the preceding line in the same cycle the new camera word is
    // accepted. Avoid halving ingress bandwidth with a per-word read state.
    (* ram_style = "distributed" *) logic [15:0] chroma_line [0:PAIRS-1];
    wire [15:0] previous_chroma = chroma_line[pair_index];
    logic [31:0] luma_word, cb_word, cr_word;
    logic [2:0] pending;
    logic [1:0] pad_plane;
    logic [10:0] pad_x, pad_y;

    function automatic logic [7:0] average(input logic [7:0] a, b);
        logic [8:0] sum;
        sum = {1'b0, a} + {1'b0, b} + 9'd1;
        return sum[8:1];
    endfunction

    wire accept = in_valid && in_ready;
    wire last_pair = pair_index == PAIR_BITS'(PAIRS - 1);
    wire last_row = row == 11'(HEIGHT - 1);
    wire pad_row_end = pad_x == (pad_plane == 0 ? 11'(WIDTH - 4) : 11'(WIDTH / 2 - 4));
    wire pad_plane_end = pad_y == (pad_plane == 0 ? 11'(CODED_HEIGHT - 1) : 11'(CODED_HEIGHT / 2 - 1));

    assign in_ready = !reset && ((state == START && capture_open) || state == INPUT_WORD);
    assign pixel_valid = !reset && (state == SEND_WORDS || state == PAD);
    assign source_valid = !reset && state == FRAME_DONE;

    always_comb begin
        if (state == PAD) begin
            pixel_plane = pad_plane;
            pixel_x = pad_x;
            pixel_y = pad_y;
            pixel_data = 32'h80808080;
        end else if (pending[0]) begin
            pixel_plane = 0;
            pixel_x = 11'(pair_index >> 1) << 2;
            pixel_y = row;
            pixel_data = luma_word;
        end else begin
            pixel_plane = pending[1] ? 2'd1 : 2'd2;
            pixel_x = 11'(pair_index >> 2) << 2;
            pixel_y = row >> 1;
            pixel_data = pending[1] ? cb_word : cr_word;
        end
    end

    always_ff @(posedge clk)
        if (accept && (state == INPUT_WORD || in_sof) && !row[0])
            chroma_line[pair_index] <= {in_data[31:24], in_data[15:8]};

    // The input must hold its word and sidebands until accepted. A bridge
    // from the non-stallable CSI stream must report any dropped input word.
    always_ff @(posedge clk) begin
        if (reset) begin
            state <= START;
            pair_index <= 0;
            row <= 0;
            pending <= 0;
            source_good <= 0;
        end else begin
            case (state)
                START, INPUT_WORD: if (accept && (state == INPUT_WORD || in_sof)) begin
                    if (in_fault || in_eol != last_pair || (state == INPUT_WORD && in_sof)) begin
                        source_good <= 0;
                        state <= FRAME_DONE;
                    end else begin
                        luma_word <= {in_data[23:16], in_data[7:0], luma_word[31:16]};
                        if (row[0]) begin
                            cb_word <= {average(previous_chroma[7:0], in_data[15:8]), cb_word[31:8]};
                            cr_word <= {average(previous_chroma[15:8], in_data[31:24]), cr_word[31:8]};
                        end
                        if (pair_index[0]) begin
                            pending <= (row[0] && (&pair_index[1:0])) ? 3'b111 : 3'b001;
                            state <= SEND_WORDS;
                        end else begin
                            pair_index <= pair_index + 1'b1;
                            state <= INPUT_WORD;
                        end
                    end
                end
                SEND_WORDS: if (pixel_ready) begin
                    if (pending[0]) pending[0] <= 0;
                    else if (pending[1]) pending[1] <= 0;
                    else pending[2] <= 0;

                    if (pending == 3'b001 || pending == 3'b100) begin
                        if (last_pair && last_row) begin
                            if (CODED_HEIGHT > HEIGHT) begin
                                pad_plane <= 0;
                                pad_x <= 0;
                                pad_y <= 11'(HEIGHT);
                                state <= PAD;
                            end else begin
                                source_good <= 1;
                                state <= FRAME_DONE;
                            end
                        end else begin
                            pair_index <= last_pair ? '0 : pair_index + 1'b1;
                            if (last_pair) row <= row + 1'b1;
                            state <= INPUT_WORD;
                        end
                    end
                end
                PAD: if (pixel_ready) begin
                    if (!pad_row_end) pad_x <= pad_x + 11'd4;
                    else begin
                        pad_x <= 0;
                        if (!pad_plane_end) pad_y <= pad_y + 1'b1;
                        else if (pad_plane == 2) begin
                            source_good <= 1;
                            state <= FRAME_DONE;
                        end else begin
                            pad_plane <= pad_plane + 1'b1;
                            pad_y <= 11'(HEIGHT / 2);
                        end
                    end
                end
                FRAME_DONE: if (source_ready) begin
                    row <= 0;
                    pair_index <= 0;
                    state <= START;
                end
                default: state <= START;
            endcase
        end
    end

    initial begin
        if (WIDTH < 8 || WIDTH > 2048 || WIDTH % 8 != 0 || HEIGHT < 2 || HEIGHT % 2 != 0 ||
            CODED_HEIGHT < HEIGHT || CODED_HEIGHT > 2048 || CODED_HEIGHT % 2 != 0)
            $fatal(1, "Invalid camera source geometry");
    end
endmodule
