`timescale 1ns/1ps
// Simulation only. No setup/hold, metastability, placement or pin delays.
module BUFG(input wire I, output wire O);
    assign O = I;
endmodule
module OBUFT(input wire I, T, output wire O);
    assign O = T ? 1'bz : I;
endmodule

`ifndef VENDOR_CDC
module xpm_cdc_gray #(parameter WIDTH=1, DEST_SYNC_FF=3, INIT_SYNC_FF=1) (
    input wire src_clk, dest_clk, input wire [WIDTH-1:0] src_in_bin,
    output wire [WIDTH-1:0] dest_out_bin
);
    reg [WIDTH-1:0] source = 0;
    reg [DEST_SYNC_FF*WIDTH-1:0] samples = 0;
    always @(posedge src_clk) source <= src_in_bin;
    always @(posedge dest_clk) samples <= (samples << WIDTH) | source;
    assign dest_out_bin = samples[DEST_SYNC_FF*WIDTH-1-:WIDTH];
endmodule
module xpm_cdc_async_rst #(parameter DEST_SYNC_FF=3, RST_ACTIVE_HIGH=0) (
    input wire src_arst, dest_clk, output wire dest_arst
);
    // Match the vendor default (active low), including short reset pulses.
    wire active = RST_ACTIVE_HIGH ? src_arst : !src_arst;
    reg [DEST_SYNC_FF-1:0] samples = '0;
    always @(posedge dest_clk or posedge active)
        if (active) samples <= '1;
        else samples <= samples << 1;
    assign dest_arst = RST_ACTIVE_HIGH ? samples[DEST_SYNC_FF-1] : !samples[DEST_SYNC_FF-1];
endmodule
`endif

// Only the synchronous, equal-width first-word fall-through mode is needed.
module xpm_fifo_sync #(
    parameter FIFO_MEMORY_TYPE="block", FIFO_WRITE_DEPTH=128,
    WRITE_DATA_WIDTH=34, READ_DATA_WIDTH=34, READ_MODE="fwft",
    FIFO_READ_LATENCY=0, USE_ADV_FEATURES="0000"
) (
    input wire wr_clk, rst, wr_en, rd_en, sleep, injectsbiterr, injectdbiterr,
    input wire [WRITE_DATA_WIDTH-1:0] din,
    output wire [READ_DATA_WIDTH-1:0] dout,
    output wire full, empty, wr_rst_busy, rd_rst_busy
);
    initial if (WRITE_DATA_WIDTH != READ_DATA_WIDTH || READ_MODE != "fwft" ||
                FIFO_READ_LATENCY != 0 || (FIFO_WRITE_DEPTH & (FIFO_WRITE_DEPTH-1)) != 0)
        $fatal(1,"Unsupported simulation FIFO parameters");
    reg [WRITE_DATA_WIDTH-1:0] memory [0:FIFO_WRITE_DEPTH-1];
    reg [$clog2(FIFO_WRITE_DEPTH)-1:0] wr, rd;
    reg [1:0] busy;
    integer count;
    assign wr_rst_busy = rst || |busy;
    assign rd_rst_busy = wr_rst_busy;
    assign full = count == FIFO_WRITE_DEPTH;
    assign empty = count == 0;
    assign dout = memory[rd];
    always @(posedge wr_clk) begin
        if (rst) begin
            wr <= 0;
            rd <= 0;
            count <= 0;
            busy <= '1;
        end else begin
            busy <= busy << 1;
            if (wr_en) begin
                if (full || wr_rst_busy) $fatal(1,"FIFO overflow or busy");
                memory[wr] <= din;
                wr <= wr + 1'b1;
            end
            if (rd_en) begin
                if (empty || rd_rst_busy) $fatal(1,"FIFO underflow or busy");
                rd <= rd + 1'b1;
            end
            if (wr_en != rd_en) count <= wr_en ? count+1 : count-1;
        end
    end
endmodule
