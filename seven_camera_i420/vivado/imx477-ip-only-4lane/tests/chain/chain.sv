`timescale 1ns/1ps

// RAW12 color bars through the generated Bayer, 4:2:0 VPSS and planar writer RTL.
module planar_writer_tb;
    // Simulated LPDDR5 slot. Plane offsets are relative to the first Y byte.
    localparam logic [31:0] FRAME_BASE = 32'hb0000000;
    localparam int WIDTH = 2028, HEIGHT = 32, STRIDE = 2048;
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

    logic [8:0] ctrl_addr;
    logic [31:0] ctrl_data;
    logic ctrl_awvalid = 0, ctrl_wvalid = 0;
    wire ctrl_awready, ctrl_wready, ctrl_bvalid, done;
    wire [1:0] ctrl_bresp;
    logic [23:0] video_data;
    wire [71:0] rgb, yuv;
    wire [8:0] rgb_keep, rgb_strb, yuv_keep, yuv_strb;
    wire rgb_id, rgb_dest, yuv_id, yuv_dest;
    wire rs,rl,rv,rr,ys,yl,yv,yr;
    wire [2:0] ar,wr,bv;
    wire [1:0] br [0:2];
    int sel = 0;
    assign ctrl_awready = ar[sel];
    assign ctrl_wready = wr[sel];
    assign ctrl_bvalid = bv[sel];
    assign ctrl_bresp = br[sel];
    logic [63:0] table_csc [0:36];
    int rgb_count=0, yuv_count=0, checked=0;
    always @(posedge clk) begin
        if (rv && rr) begin
            if (rs!==(rgb_count==0) || rl!==(rgb_count%(WIDTH/2)==WIDTH/2-1)) $fatal(1,"RGB framing");
            rgb_count<=rgb_count+1;
        end
        if (yv && yr) begin
            if (ys!==(yuv_count==0) || yl!==(yuv_count%(WIDTH/2)==WIDTH/2-1)) $fatal(1,"YUV framing");
            yuv_count<=yuv_count+1;
        end
    end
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

    bayer12_v_demosaic bayer (
        .ap_clk(clk), .ap_rst_n(resetn),
        .s_axi_CTRL_AWADDR(ctrl_addr[5:0]), .s_axi_CTRL_AWVALID(ctrl_awvalid && sel==2), .s_axi_CTRL_AWREADY(ar[2]),
        .s_axi_CTRL_WDATA(ctrl_data), .s_axi_CTRL_WSTRB(4'hf),
        .s_axi_CTRL_WVALID(ctrl_wvalid && sel==2), .s_axi_CTRL_WREADY(wr[2]),
        .s_axi_CTRL_BVALID(bv[2]), .s_axi_CTRL_BREADY(1'b1), .s_axi_CTRL_BRESP(br[2]),
        .s_axi_CTRL_ARADDR(6'd0), .s_axi_CTRL_ARVALID(1'b0), .s_axi_CTRL_RREADY(1'b0),
        .s_axis_video_TDATA(video_data), .s_axis_video_TVALID(video_valid), .s_axis_video_TREADY(video_ready),
        .s_axis_video_TUSER(sof), .s_axis_video_TLAST(eol), .s_axis_video_TKEEP(3'h7),
        .s_axis_video_TSTRB(3'h7), .s_axis_video_TID(1'b0), .s_axis_video_TDEST(1'b0),
        .m_axis_video_TDATA(rgb), .m_axis_video_TVALID(rv), .m_axis_video_TREADY(rr),
        .m_axis_video_TKEEP(rgb_keep), .m_axis_video_TSTRB(rgb_strb),
        .m_axis_video_TID(rgb_id), .m_axis_video_TDEST(rgb_dest), .m_axis_video_TUSER(rs), .m_axis_video_TLAST(rl)
    );

    csc12_v_csc csc (
        .ap_clk(clk), .ap_rst_n(resetn),
        .s_axi_CTRL_AWADDR(ctrl_addr[8:0]), .s_axi_CTRL_AWVALID(ctrl_awvalid && sel==1), .s_axi_CTRL_AWREADY(ar[1]),
        .s_axi_CTRL_WDATA(ctrl_data), .s_axi_CTRL_WSTRB(4'hf),
        .s_axi_CTRL_WVALID(ctrl_wvalid && sel==1), .s_axi_CTRL_WREADY(wr[1]),
        .s_axi_CTRL_BVALID(bv[1]), .s_axi_CTRL_BREADY(1'b1), .s_axi_CTRL_BRESP(br[1]),
        .s_axi_CTRL_ARADDR(9'd0), .s_axi_CTRL_ARVALID(1'b0), .s_axi_CTRL_RREADY(1'b0),
        .s_axis_video_TDATA(rgb), .s_axis_video_TVALID(rv), .s_axis_video_TREADY(rr),
        .s_axis_video_TUSER(rs), .s_axis_video_TLAST(rl), .s_axis_video_TKEEP(rgb_keep),
        .s_axis_video_TSTRB(rgb_strb), .s_axis_video_TID(rgb_id), .s_axis_video_TDEST(rgb_dest),
        .m_axis_video_TDATA(yuv), .m_axis_video_TVALID(yv), .m_axis_video_TREADY(yr),
        .m_axis_video_TKEEP(yuv_keep), .m_axis_video_TSTRB(yuv_strb),
        .m_axis_video_TID(yuv_id), .m_axis_video_TDEST(yuv_dest), .m_axis_video_TUSER(ys), .m_axis_video_TLAST(yl)
    );

    imx477_writer writer (
        .ap_clk(clk), .ap_rst_n(resetn), .interrupt(done),
        .s_axi_CTRL_AWADDR(ctrl_addr[6:0]), .s_axi_CTRL_AWVALID(ctrl_awvalid && sel==0), .s_axi_CTRL_AWREADY(ar[0]),
        .s_axi_CTRL_WDATA(ctrl_data), .s_axi_CTRL_WSTRB(4'hf),
        .s_axi_CTRL_WVALID(ctrl_wvalid && sel==0), .s_axi_CTRL_WREADY(wr[0]),
        .s_axi_CTRL_BVALID(bv[0]), .s_axi_CTRL_BREADY(1'b1), .s_axi_CTRL_BRESP(br[0]),
        .s_axi_CTRL_ARADDR(7'd0), .s_axi_CTRL_ARVALID(1'b0), .s_axi_CTRL_RREADY(1'b0),
        .s_axis_video_TDATA(yuv), .s_axis_video_TVALID(yv), .s_axis_video_TREADY(yr),
        .s_axis_video_TUSER(ys), .s_axis_video_TLAST(yl), .s_axis_video_TKEEP(yuv_keep),
        .s_axis_video_TSTRB(yuv_strb), .s_axis_video_TID(yuv_id), .s_axis_video_TDEST(yuv_dest),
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

    task automatic write_reg(input logic [8:0] address, input logic [31:0] value);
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

    // Four wide RGGB stripes. Check each interior away from filter boundaries.
    function automatic [23:0] stripe(input int row, col);
        case (col / 512)
            0: return row[0] ? 24'h0 : 24'h000fff;
            1: return row[0] ? 24'h000fff : 24'hfff000;
            2: return row[0] ? 24'hfff000 : 24'h0;
            default: return 24'hffffff;
        endcase
    endfunction
    task automatic sample(input int addr, expected);
        int actual;
        begin
            actual = memory[addr];
            if ($isunknown(memory[addr]) || actual < expected-2 || actual > expected+2)
                $fatal(1,"addr %h expected %0d +/- 2, got %h",addr,expected,memory[addr]);
            checked++;
        end
    endtask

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
        sel=1;
        $readmemh("csc.hex",table_csc);
        table_csc[3][31:0]=HEIGHT;
        table_csc[7][31:0]=HEIGHT-1;
        for (int i=0;i<37;i++) write_reg(table_csc[i][40:32], table_csc[i][31:0]);
        sel=2;
        write_reg('h10,WIDTH);
        write_reg('h18,HEIGHT);
        write_reg('h28,0);
        write_reg('h00,1);

        for (int row = 0; row < HEIGHT; row++) begin
            if (!(row%100)) $display("VIDEO_ROW %0d", row);
            for (int col = 0; col < WIDTH; col += 2) begin
                @(negedge clk);
                sof = row == 0 && col == 0;
                eol = col == WIDTH - 2;
                video_data = stripe(row,col);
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
        if (rgb_count!=WIDTH*HEIGHT/2 || yuv_count!=WIDTH*HEIGHT/2) $fatal(1,"Wrong pixel counts");
        for (int bar=0;bar<4;bar++) begin
            int yy,uu,vv;
            case (bar)
                0: begin yy=63; uu=102; vv=240; end
                1: begin yy=173; uu=42; vv=26; end
                2: begin yy=32; uu=240; vv=118; end
                default: begin yy=235; uu=128; vv=128; end
            endcase
            for (int row=8;row<HEIGHT-8;row+=2)
                for (int col=bar*512+32;col<bar*512+480;col+=2) begin
                    sample(Y_BASE+row*STRIDE+col,yy);
                    sample(Y_BASE+row*STRIDE+col+1,yy);
                    sample(Y_BASE+(row+1)*STRIDE+col,yy);
                    sample(Y_BASE+(row+1)*STRIDE+col+1,yy);
                    sample(U_BASE+row*STRIDE/4+col/2,uu);
                    sample(V_BASE+row*STRIDE/4+col/2,vv);
                end
        end
        $display("CHAIN_PASS RGB=%0d YUV=%0d interior_bytes=%0d",rgb_count,yuv_count,checked);
        passed = 1;
        $display("PLANAR_WRITER_PASS width=%0d height=%0d active=%0d written=%0d slot=%0d stalls=%0d", WIDTH, HEIGHT, ACTIVE_BYTES, writes, SLOT_BYTES, stalls);
        $finish;
    end

    initial begin
        #2500000;
        $fatal(1, "Planar writer simulation timed out");
    end
endmodule
