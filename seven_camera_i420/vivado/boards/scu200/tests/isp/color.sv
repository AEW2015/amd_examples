`timescale 1ns / 1ps
// Optional test for the generated VPSS color conversion HLS RTL.
// The input bus is packed G, B, R from least to most significant within
// each pixel. Check the 4:2:2 output order using five constant-color frames.
module color #(parameter BITS=12);
    localparam BYTE_LANES = 6*BITS/8;
    localparam [BITS-1:0] FULL = {BITS{1'b1}}, ZERO = 0;
    reg clk=0, reset=0;
    always #5 clk=!clk;
    initial #1 reset=1;

    // Replay the exact CSC writes from the production COE source. This
    // isolated color test omits the Bayer block and the traffic generator.
    reg [63:0] commands [0:36];
    reg [31:0] awaddr, wdata;
    reg awvalid=0, wvalid=0;
    wire bready=1'b1;
    wire bvalid, awready, wready;
    wire [1:0] bresp;
    string rom;
    integer cmd;
    initial begin
        if (!$value$plusargs("PROGRAM=%s",rom)) $fatal(1,"Missing CSC program");
        $readmemh(rom,commands);
    end
    task automatic write_ctrl(input [63:0] command);
        begin
            @(negedge clk);
            {awaddr,wdata}=command;
            awvalid=1; wvalid=1;
            while (awvalid || wvalid) begin
                @(posedge clk);
                if (awready) awvalid<=0;
                if (wready) wvalid<=0;
                @(negedge clk);
            end
            while (!bvalid) @(negedge clk);
            if (bresp!==0) $fatal(1,"VPSS register rejected");
        end
    endtask

    // Use a shorter 128x32 image. The optional 8-bit fixture shares the
    // register map with the 12-bit design and uses scaled offsets and clamps.
    reg [31:0] wd;
    always @* case(awaddr[8:0])
        'h20: wd=128;
        'h28: wd=32;
        'h38: wd=127;
        'h48: wd=31;
        'h98,'ha0,'ha8,'hb0,'hb8,'h108,'h110,'h118,'h120,'h128:
            wd=wdata>>(12-BITS);
        default: wd=wdata;
    endcase
    wire [6*BITS-1:0] pix_out;
    wire os,ov,oe,ir;
    reg [6*BITS-1:0] pix_in=0;
    reg initpix=0,eol=0,iv=0;
    `CSC_MODULE csc (
        .ap_clk(clk),.ap_rst_n(!reset),
        .s_axi_CTRL_AWADDR(awaddr[8:0]),.s_axi_CTRL_AWVALID(awvalid&&awaddr[16]),
        .s_axi_CTRL_AWREADY(awready),.s_axi_CTRL_WDATA(wd),
        .s_axi_CTRL_WVALID(wvalid&&awaddr[16]),.s_axi_CTRL_WREADY(wready),
        .s_axi_CTRL_WSTRB(4'hf),.s_axi_CTRL_BRESP(bresp),
        .s_axi_CTRL_BVALID(bvalid),.s_axi_CTRL_BREADY(bready),
        .s_axi_CTRL_ARVALID(1'b0),.s_axi_CTRL_ARADDR(9'b0),.s_axi_CTRL_RREADY(1'b1),
        .s_axis_video_TDATA(pix_in),.s_axis_video_TUSER(initpix),
        .s_axis_video_TLAST(eol),.s_axis_video_TVALID(iv),.s_axis_video_TREADY(ir),
        .s_axis_video_TID(1'b0),.s_axis_video_TDEST(1'b0),
        .s_axis_video_TKEEP({BYTE_LANES{1'b1}}),.s_axis_video_TSTRB({BYTE_LANES{1'b1}}),
        .m_axis_video_TDATA(pix_out),.m_axis_video_TUSER(os),
        .m_axis_video_TLAST(oe),.m_axis_video_TVALID(ov),.m_axis_video_TREADY(1'b1)
    );

    integer x,y,pass,output_pairs=0;
    task check_channel(input integer lane, input integer expected);
        integer actual;
        begin
            actual = pix_out[(lane+1)*BITS-1 -: 8];
            if ((^actual === 1'bx) || actual < expected-2 || actual > expected+2)
                $fatal(1, "Frame %0d lane %0d expected %0d +/- 2, got %0d",
                       output_pairs/2048, lane, expected, actual);
        end
    endtask
    task check_pair(input integer luma, input integer u, input integer v);
        begin
            check_channel(0,luma);
            check_channel(1,u);
            check_channel(2,luma);
            check_channel(3,v);
        end
    endtask
    always @(posedge clk) if(ov) begin
        if(os!==(output_pairs%2048==0)) $fatal(1,"SOF error");
        if(oe!==(output_pairs%64==63)) $fatal(1,"EOL error");
        case(output_pairs/2048)
            0: check_pair(63,102,240);
            1: check_pair(173,42,26);
            2: check_pair(32,240,118);
            3: check_pair(16,128,128);
            4: check_pair(235,128,128);
            default: $fatal(1,"Extra frame");
        endcase
        output_pairs=output_pairs+1;
    end
    initial begin
        repeat(5) @(negedge clk);
        reset=0;
        for (cmd=0; cmd<37; cmd=cmd+1) write_ctrl(commands[cmd]);
        for(pass=0;pass<5;pass=pass+1) begin
            for(y=0;y<32;y=y+1) for(x=0;x<64;x=x+1) begin
                @(negedge clk);
                case(pass)
                    0: pix_in={2{FULL,ZERO,ZERO}};
                    1: pix_in={2{ZERO,ZERO,FULL}};
                    2: pix_in={2{ZERO,FULL,ZERO}};
                    3: pix_in={2{ZERO,ZERO,ZERO}};
                    4: pix_in={2{FULL,FULL,FULL}};
                endcase
                iv=1;
                initpix=(y==0 && x==0);
                eol=(x==63);
                @(posedge clk);
                while(!ir) @(posedge clk);
            end
            @(negedge clk);
            iv=0;
        end
        wait(output_pairs==10240);
        repeat(50) @(posedge clk);
        $display("VPSS PASS %0d-bit CSC, 5 frames, %0d YUYV pairs",BITS,output_pairs);
        $finish;
    end
    initial #250000 $fatal(1,"Timeout at output pair %0d",output_pairs);
endmodule
