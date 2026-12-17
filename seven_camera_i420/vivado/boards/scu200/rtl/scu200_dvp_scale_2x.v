`timescale 1ns/1ps

// Expand a 960x540 YUYV camera raster to the existing 1920x1080 writer format.
// Two line banks allow input to fill the next line while the current line is
// replayed. A source fault or buffer overrun invalidates the current frame.
module scu200_dvp_scale_2x #(
    parameter integer INPUT_PAIRS = 480
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 clk CLK",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME clk, FREQ_HZ 100000000, ASSOCIATED_RESET reset" *)
    input wire clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 reset RST",
       X_INTERFACE_PARAMETER = "XIL_INTERFACENAME reset, POLARITY ACTIVE_HIGH" *)
    input wire reset,
    input wire in_valid, in_sof, in_eol, in_fault,
    input wire [31:0] in_data,
    input wire [63:0] in_frame_id, in_ticks,
    output reg out_valid, out_sof, out_eol, out_fault,
    output wire [31:0] out_data,
    output reg [63:0] out_frame_id, out_ticks
);
    localparam integer PAIR_BITS = $clog2(INPUT_PAIRS);
    localparam integer LINE_DEPTH = 1 << PAIR_BITS;

    (* ram_style = "block" *) reg [31:0] pixels [0:2*LINE_DEPTH-1];
    reg [PAIR_BITS-1:0] write_pair;
    reg [PAIR_BITS:0] read_pair;
    reg write_bank, read_bank, second_row, accepting;
    reg [1:0] lines;
    reg [31:0] sample;
    reg second_pixel;
    reg line_sof [0:1];
    reg [63:0] line_frame_id [0:1], line_ticks [0:1];
    reg [63:0] active_frame_id, active_ticks;

    wire reading = lines != 0;
    wire end_row = read_pair == 2*INPUT_PAIRS-1;
    wire retire = reading && second_row && end_row;
    wire capture = in_valid && (accepting || in_sof);
    wire bad_line = capture && (in_eol != (write_pair == INPUT_PAIRS-1));
    wire discard = in_fault || bad_line || (capture && lines == 2 && !retire);
    wire commit = capture && in_eol && !discard;
    wire [7:0] y = second_pixel ? sample[23:16] : sample[7:0];
    assign out_data = {sample[31:24], y, sample[15:8], y};

    always @(posedge clk) begin
        if (capture && !discard && !reset)
            pixels[{write_bank, write_pair}] <= in_data;
        if (reading)
            sample <= pixels[{read_bank, read_pair[PAIR_BITS:1]}];
    end

    always @(posedge clk) begin
        if (reset) begin
            lines <= 0;
            write_pair <= 0;
            read_pair <= 0;
            write_bank <= 0;
            read_bank <= 0;
            second_row <= 0;
            accepting <= 0;
            out_valid <= 0;
            out_sof <= 0;
            out_eol <= 0;
            out_fault <= 0;
            active_frame_id <= 0;
            active_ticks <= 0;
            out_frame_id <= 0;
            out_ticks <= 0;
            second_pixel <= 0;
        end else begin
            out_valid <= reading && !discard;
            out_sof <= reading && line_sof[read_bank] && !second_row && read_pair == 0;
            out_eol <= reading && end_row;
            out_fault <= discard;
            out_frame_id <= discard ? active_frame_id : line_frame_id[read_bank];
            out_ticks <= discard ? active_ticks : line_ticks[read_bank];
            second_pixel <= read_pair[0];

            if (discard) begin
                lines <= 0;
                write_pair <= 0;
                read_pair <= 0;
                write_bank <= 0;
                read_bank <= 0;
                second_row <= 0;
                accepting <= 0;
            end else begin
                case ({commit, retire})
                    2'b10: lines <= lines + 1'b1;
                    2'b01: lines <= lines - 1'b1;
                    default: begin end
                endcase
                if (capture) begin
                    if (in_sof) begin
                        accepting <= 1;
                        active_frame_id <= in_frame_id;
                        active_ticks <= in_ticks;
                    end
                    if (write_pair == 0) begin
                        line_sof[write_bank] <= in_sof;
                        line_frame_id[write_bank] <= in_sof ? in_frame_id : active_frame_id;
                        line_ticks[write_bank] <= in_sof ? in_ticks : active_ticks;
                    end
                    if (commit) begin
                        write_pair <= 0;
                        write_bank <= !write_bank;
                    end else write_pair <= write_pair + 1'b1;
                end
                if (reading) begin
                    if (end_row) begin
                        read_pair <= 0;
                        second_row <= !second_row;
                        if (second_row) read_bank <= !read_bank;
                    end else read_pair <= read_pair + 1'b1;
                end
            end
        end
    end
endmodule
