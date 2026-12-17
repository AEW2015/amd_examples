`timescale 1ns / 1ps
// Simulation only. The real VPSS CSC register program is read from the project.
module check_color;
    localparam WIDTH=2028, HEIGHT=8, PAIRS=WIDTH/2, FRAME=PAIRS*HEIGHT;
    localparam COLORS=6;
    reg clk=0, reset=0;
    always #5 clk=!clk;
    initial #1 reset=1;
    reg [63:0] commands [0:36];
    reg [31:0] awaddr, wdata;
    reg awvalid=0, wvalid=0;
    wire bvalid, awready, wready;
    wire [1:0] bresp;
    string rom;
    task automatic write_ctrl(input [63:0] command);
        begin
            @(negedge clk);
            {awaddr,wdata}=command;
            // Keep the native width and shorten only the frame height.
            if(awaddr==32'h28) wdata=HEIGHT;
            if(awaddr==32'h48) wdata=HEIGHT-1;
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

    wire [71:0] yuv_out;
    wire os,ov,oe,ir;
    reg [71:0] rgb_in=0;
    reg initpix=0,eol=0,iv=0;
    reg ready=0;
    integer cycles=0;
    always @(negedge clk) begin
        cycles=cycles+1;
        ready=(cycles%13>1);
    end
    `CSC_MODULE csc (
        .ap_clk(clk),.ap_rst_n(!reset),
        .s_axi_CTRL_AWADDR(awaddr[8:0]),.s_axi_CTRL_AWVALID(awvalid),
        .s_axi_CTRL_AWREADY(awready),.s_axi_CTRL_WDATA(wdata),
        .s_axi_CTRL_WVALID(wvalid),.s_axi_CTRL_WREADY(wready),
        .s_axi_CTRL_WSTRB(4'hf),.s_axi_CTRL_BRESP(bresp),
        .s_axi_CTRL_BVALID(bvalid),.s_axi_CTRL_BREADY(1'b1),
        .s_axi_CTRL_ARVALID(1'b0),.s_axi_CTRL_ARADDR(9'b0),.s_axi_CTRL_RREADY(1'b1),
        .s_axis_video_TDATA(rgb_in),.s_axis_video_TUSER(initpix),
        .s_axis_video_TLAST(eol),.s_axis_video_TVALID(iv),.s_axis_video_TREADY(ir),
        .s_axis_video_TID(1'b0),.s_axis_video_TDEST(1'b0),
        .s_axis_video_TKEEP(9'h1ff),.s_axis_video_TSTRB(9'h1ff),
        .m_axis_video_TDATA(yuv_out),.m_axis_video_TUSER(os),
        .m_axis_video_TLAST(oe),.m_axis_video_TVALID(ov),.m_axis_video_TREADY(ready)
    );

    // G occupies the low bits, followed by B and R. Use alternating black and
    // white for the last test to distinguish the first and second luma lanes.
    localparam [11:0] FULL=4095, ZERO=0;
    function automatic [71:0] source_pair(input integer frame);
        case(frame)
            0: source_pair={2{FULL,ZERO,ZERO}};
            1: source_pair={2{ZERO,ZERO,FULL}};
            2: source_pair={2{ZERO,FULL,ZERO}};
            3: source_pair=0;
            4: source_pair={6{FULL}};
            default: source_pair={{3{FULL}},{3{ZERO}}};
        endcase
    endfunction

    // Expected limited-range BT.709 values after taking the eight MSBs.
    function automatic [31:0] expected_pair(input integer frame);
        case(frame)
            0: expected_pair={8'd240,8'd63,8'd102,8'd63};
            1: expected_pair={8'd26,8'd173,8'd42,8'd173};
            2: expected_pair={8'd118,8'd32,8'd240,8'd32};
            3: expected_pair={8'd128,8'd16,8'd128,8'd16};
            4: expected_pair={8'd128,8'd235,8'd128,8'd235};
            default: expected_pair={8'd128,8'd235,8'd128,8'd16};
        endcase
    endfunction

    // Independent 12-bit fixed-point reference for saturated primaries.
    function automatic [11:0] sample(input integer coeff, input integer offset);
        integer raw;
        begin
            raw=((4095*coeff+2048)>>>12)+offset;
            sample=(raw<256) ? 256 : ((raw>3840) ? 3840 : raw);
        end
    endfunction
    function automatic [47:0] reference_pair(input integer frame, input integer odd);
        integer r,g,b;
        reg [11:0] y0,y1,cb,cr;
        begin
            r=(frame==0 || frame==4);
            g=(frame==1 || frame==4);
            b=(frame==2 || frame==4);
            y0=sample(745*r+2506*g+253*b,264);
            y1=(frame==5) ? sample(3504,264) : y0;
            cb=odd ? 0 : sample(-411*r-1381*g+1792*b,2056);
            cr=odd ? 0 : sample(1792*r-1628*g-164*b,2056);
            reference_pair={cr,y1,cb,y0};
        end
    endfunction

    integer x,y,pass,cmd,count=0,stalls=0;
    reg held=0;
    reg [73:0] saved;
    reg [31:0] expected;
    wire [31:0] actual={yuv_out[47:40],yuv_out[35:28],yuv_out[23:16],yuv_out[11:4]};
    always @(posedge clk) if(!reset) begin
        if(held && (!ov || {os,oe,yuv_out}!==saved)) $fatal(1,"Output changed under backpressure");
        held=(ov && !ready);
        if(held) begin
            saved={os,oe,yuv_out};
            stalls=stalls+1;
        end
        if(ov && ready) begin
            if(count>=FRAME*COLORS) $fatal(1,"Unexpected extra pair");
            if(os!==(count%FRAME==0)) $fatal(1,"SOF error at %0d",count);
            if(oe!==(count%PAIRS==PAIRS-1)) $fatal(1,"EOL error at %0d",count);
            if(yuv_out[47:0]!==reference_pair(count/FRAME,(count/PAIRS)%2))
                $fatal(1,"Pair %0d expected 12-bit %h got %h",count,reference_pair(count/FRAME,(count/PAIRS)%2),yuv_out[47:0]);
            expected=expected_pair(count/FRAME);
            if((count/PAIRS)%2) expected=expected & 32'h00ff00ff;
            if(actual!==expected) $fatal(1,"Pair %0d expected %h got %h, bus %h",count,expected,actual,yuv_out);
            count=count+1;
        end
    end
    initial begin
        if (!$value$plusargs("PROGRAM=%s",rom)) $fatal(1,"Missing CSC program");
        $readmemh(rom,commands);
        repeat(5) @(negedge clk);
        reset=0;
        for(cmd=0;cmd<37;cmd=cmd+1) write_ctrl(commands[cmd]);
        for(pass=0;pass<COLORS;pass=pass+1) begin
            for(y=0;y<HEIGHT;y=y+1) for(x=0;x<PAIRS;x=x+1) begin
                @(negedge clk);
                rgb_in=source_pair(pass);
                iv=1;
                initpix=(y==0 && x==0);
                eol=(x==PAIRS-1);
                @(posedge clk);
                while(!ir) @(posedge clk);
            end
            @(negedge clk);
            iv=0;
        end
        wait(count==FRAME*COLORS);
        repeat(50) @(posedge clk);
        if(stalls<1) $fatal(1,"Missing backpressure");
        $display("CSC420_PASS 12-bit VPSS, %0d frames of %0d x %0d, %0d pairs, %0d stalled cycles",COLORS,WIDTH,HEIGHT,count,stalls);
        $finish;
    end
    initial #2000000 $fatal(1,"Timeout at output pair %0d",count);
endmodule
