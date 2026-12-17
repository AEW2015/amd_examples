`timescale 1ns/1ps

// Exercise the generated catalog writer independently of the color matrix.
module planar_writer_tb;
    // Simulated LPDDR5 slot. Plane offsets are relative to the first Y byte.
    localparam logic [31:0] FRAME_BASE = 32'hb0000000;
    localparam int WIDTH = 2028, HEIGHT = 1080, STRIDE = 2048;
    localparam int Y_BASE = 0, U_BASE = STRIDE * HEIGHT, V_BASE = STRIDE * HEIGHT * 5 / 4;
    localparam int ACTIVE_BYTES = WIDTH * HEIGHT * 3 / 2;
    localparam int SLOT_BYTES = STRIDE * HEIGHT * 3 / 2;
    localparam int Y_WRITE = 16 * ((WIDTH + 15) / 16);
    localparam int C_WRITE = 16 * ((WIDTH / 2 + 15) / 16);
    localparam int WRITE_BYTES = (Y_WRITE + C_WRITE) * HEIGHT;
    bit passed = 0;
    int cycles = 0, stalls = 0;
    logic clk = 0, resetn = 0;
    always #5 clk = !clk;

    logic [6:0] ctrl_addr;
    logic [31:0] ctrl_data;
    logic ctrl_awvalid = 0, ctrl_wvalid = 0;
    wire ctrl_awready, ctrl_wready, ctrl_bvalid, done;
    wire [1:0] ctrl_bresp;
    logic [71:0] video_data;
    logic video_valid = 0, sof = 0, eol = 0;
    wire video_ready;

    wire [31:0] awaddr;
    wire [7:0] awlen;
    wire [2:0] awsize;
    wire [1:0] awburst;
    wire awvalid, wvalid, wlast, bready;
    wire [127:0] wdata;
    wire [15:0] wstrb;
    logic bvalid = 0;
    int beats_left = 0, write_address = 0, writes = 0;
    wire awready = resetn && !bvalid && beats_left == 0 && cycles % 5 != 0;
    wire wready = resetn && beats_left != 0 && cycles % 4 != 0;
    logic [7:0] memory [SLOT_BYTES];

    imx477_writer writer (
        .ap_clk(clk), .ap_rst_n(resetn), .interrupt(done),
        .s_axi_CTRL_AWADDR(ctrl_addr), .s_axi_CTRL_AWVALID(ctrl_awvalid), .s_axi_CTRL_AWREADY(ctrl_awready),
        .s_axi_CTRL_WDATA(ctrl_data), .s_axi_CTRL_WSTRB(4'hf),
        .s_axi_CTRL_WVALID(ctrl_wvalid), .s_axi_CTRL_WREADY(ctrl_wready),
        .s_axi_CTRL_BVALID(ctrl_bvalid), .s_axi_CTRL_BREADY(1'b1), .s_axi_CTRL_BRESP(ctrl_bresp),
        .s_axi_CTRL_ARADDR(7'd0), .s_axi_CTRL_ARVALID(1'b0), .s_axi_CTRL_RREADY(1'b0),
        .s_axis_video_TDATA(video_data), .s_axis_video_TVALID(video_valid), .s_axis_video_TREADY(video_ready),
        .s_axis_video_TUSER(sof), .s_axis_video_TLAST(eol), .s_axis_video_TKEEP(9'h1ff),
        .s_axis_video_TSTRB(9'h1ff), .s_axis_video_TID(1'b0), .s_axis_video_TDEST(1'b0),
        .m_axi_mm_video_AWADDR(awaddr), .m_axi_mm_video_AWLEN(awlen), .m_axi_mm_video_AWSIZE(awsize),
        .m_axi_mm_video_AWBURST(awburst), .m_axi_mm_video_AWVALID(awvalid), .m_axi_mm_video_AWREADY(awready),
        .m_axi_mm_video_WDATA(wdata), .m_axi_mm_video_WSTRB(wstrb), .m_axi_mm_video_WLAST(wlast),
        .m_axi_mm_video_WVALID(wvalid), .m_axi_mm_video_WREADY(wready),
        .m_axi_mm_video_BRESP(2'b00), .m_axi_mm_video_BVALID(bvalid), .m_axi_mm_video_BREADY(bready),
        .m_axi_mm_video_ARREADY(1'b0), .m_axi_mm_video_RDATA(128'd0),
        .m_axi_mm_video_RRESP(2'b00), .m_axi_mm_video_RLAST(1'b0), .m_axi_mm_video_RVALID(1'b0)
    );

    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (wvalid && !wready) stalls <= stalls + 1;
        if (bvalid && bready) bvalid <= 0;
        if (awvalid && awready) begin
            if (awsize != 4 || awburst != 1 || awaddr[3:0] != 0)
                $fatal(1, "Unexpected memory burst size, type, or alignment");
            if (awaddr < FRAME_BASE || awaddr >= FRAME_BASE + SLOT_BYTES)
                $fatal(1, "Unexpected write address %h", awaddr);
            write_address <= int'(awaddr - FRAME_BASE);
            beats_left <= int'(awlen) + 1;
        end
        if (wvalid && wready) begin
            if (wlast !== (beats_left == 1)) $fatal(1, "Unexpected AXI write burst boundary");
            for (int lane = 0; lane < 16; lane++) begin
                if (wstrb[lane]) begin
                    if (write_address + lane >= SLOT_BYTES)
                        $fatal(1, "Write outside simulated memory");
                    if (write_address < U_BASE && write_address % STRIDE >= Y_WRITE)
                        $fatal(1, "Wrote beyond Y row at %d", write_address);
                    if (write_address >= U_BASE && write_address % (STRIDE/2) >= C_WRITE)
                        $fatal(1, "Wrote beyond UV row at %d", write_address);
                    memory[write_address + lane] <= wdata[8*lane +: 8];
                end
            end
            writes <= writes + $countones(wstrb);
            write_address <= write_address + 16;
            beats_left <= beats_left - 1;
            if (wlast) bvalid <= 1;
        end
    end

    task automatic write_reg(input logic [6:0] address, input logic [31:0] value);
        @(negedge clk);
        ctrl_addr = address;
        ctrl_awvalid = 1;
        do @(posedge clk); while (!ctrl_awready);
        @(negedge clk);
        ctrl_awvalid = 0;
        ctrl_data = value;
        ctrl_wvalid = 1;
        do @(posedge clk); while (!ctrl_wready);
        @(negedge clk);
        ctrl_wvalid = 0;
        wait (ctrl_bvalid);
        if (ctrl_bresp != 0) $fatal(1, "AXI control write failed at %h", address);
        @(posedge clk);
    endtask

    function automatic logic [7:0] y(input int row, col);
        return 8'(row * 7 + col + 16);
    endfunction

    function automatic logic [7:0] u(input int row, pair);
        return 8'('h40 + row * 3 + pair);
    endfunction

    function automatic logic [7:0] v(input int row, pair);
        return 8'('ha0 + row * 3 + pair);
    endfunction

    initial begin
        foreach (memory[i]) memory[i] = 8'hcd;
        repeat (20) @(negedge clk);
        resetn = 1;
        write_reg('h10, WIDTH);
        write_reg('h18, HEIGHT);
        write_reg('h20, STRIDE);
        write_reg('h28, 41); // Y_U_V8_420
        write_reg('h30, FRAME_BASE + Y_BASE);
        // Only swap the addresses sent to the DUT. The checker is unchanged.
`ifdef LAB_SWAP_UV
        $display("WRITER_MODE swapped");
        write_reg('h3c, FRAME_BASE + V_BASE);
        write_reg('h54, FRAME_BASE + U_BASE);
`else
        $display("WRITER_MODE clean");
        write_reg('h3c, FRAME_BASE + U_BASE);
        write_reg('h54, FRAME_BASE + V_BASE);
`endif
        write_reg('h04, 1);
        write_reg('h08, 1);
        write_reg('h00, 1);

        for (int row = 0; row < HEIGHT; row++) begin
            if (!(row%100)) $display("VIDEO_ROW %0d", row);
            for (int col = 0; col < WIDTH; col += 2) begin
                @(negedge clk);
                sof = row == 0 && col == 0;
                eol = col == WIDTH - 2;
                // The low nibble of each 12-bit sample must be discarded.
                video_data = {24'd0, row[0] ? 8'd0 : v(row/2, col/2), 4'h5, y(row, col+1), 4'h3,
                    row[0] ? 8'd0 : u(row/2, col/2), 4'h6, y(row, col), 4'h1};
                video_valid = 1;
                do @(posedge clk); while (!video_ready);
            end
        end
        @(negedge clk);
        video_valid = 0;
        wait (done);
        repeat (10) @(negedge clk);
        $display("WRITER_BYTES %0d", writes);
        if (stalls == 0 || writes != WRITE_BYTES) $fatal(1, "Unexpected number of written bytes");
        for (int row = 0; row < HEIGHT; row++)
            for (int col = 0; col < WIDTH; col++)
                if (memory[Y_BASE + row*STRIDE + col] !== y(row, col))
                    $fatal(1, "Luma mismatch at row %0d col %0d", row, col);
        for (int row = 0; row < HEIGHT/2; row++)
            for (int col = 0; col < WIDTH/2; col++) begin
                if (memory[U_BASE + row*(STRIDE/2) + col] !== u(row, col) ||
                    memory[V_BASE + row*(STRIDE/2) + col] !== v(row, col))
                    $fatal(1, "Chroma mismatch at row %0d col %0d, U=%h V=%h",
                        row, col, memory[U_BASE + row*(STRIDE/2) + col], memory[V_BASE + row*(STRIDE/2) + col]);
            end
        passed = 1;
        $display("PLANAR_WRITER_PASS width=%0d height=%0d active=%0d written=%0d slot=%0d stalls=%0d", WIDTH, HEIGHT, ACTIVE_BYTES, writes, SLOT_BYTES, stalls);
        $finish;
    end

    initial begin
        #60000000;
        $fatal(1, "Planar writer simulation timed out");
    end
endmodule
