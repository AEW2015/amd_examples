`timescale 1ns/1ps
// The DUT is the generated Vivado AXI Traffic Generator, including its ROMs.
// Default uses behavioral register files. REAL_CTRL binds HLS register slaves.
// In behavioral mode stagger AXI-Lite
// address, data and response timing and then force one bad width readback.
module isp_init_tb;
    reg clk=0, resetn=0, mismatch=0;
    always #5 clk=~clk;
    wire [31:0] awaddr[0:1], wdata[0:1], araddr[0:1];
    wire [3:0] wstrb[0:1];
    wire [1:0] bresp[0:1],rresp[0:1];
    wire awvalid[0:1],awready[0:1],wvalid[0:1],wready[0:1],bready[0:1];
    wire arvalid[0:1],arready[0:1],rready[0:1];
`ifdef REAL_CTRL
    wire bvalid[0:1],rvalid[0:1];
    wire [31:0] rdata[0:1];
`else
    reg bvalid[0:1],rvalid[0:1];
    reg [31:0] rdata[0:1];
`endif
    wire done;
    wire [31:0] status;
    scu200_catalog_J31_ISP_Init_0 dut (
        .s_axi_aclk(clk), .s_axi_aresetn(resetn), .done, .status,
        .m_axi_lite_ch1_awaddr(awaddr[0]),
        .m_axi_lite_ch1_awvalid(awvalid[0]),
        .m_axi_lite_ch1_awready(awready[0]),
        .m_axi_lite_ch1_wdata(wdata[0]),
        .m_axi_lite_ch1_wstrb(wstrb[0]),
        .m_axi_lite_ch1_wvalid(wvalid[0]),
        .m_axi_lite_ch1_wready(wready[0]),
        .m_axi_lite_ch1_bresp(bresp[0]),
        .m_axi_lite_ch1_bready(bready[0]),
        .m_axi_lite_ch1_bvalid(bvalid[0]),
        .m_axi_lite_ch1_araddr(araddr[0]),
        .m_axi_lite_ch1_arvalid(arvalid[0]),
        .m_axi_lite_ch1_arready(arready[0]),
        .m_axi_lite_ch1_rdata(rdata[0]),
        .m_axi_lite_ch1_rresp(rresp[0]),
        .m_axi_lite_ch1_rready(rready[0]),
        .m_axi_lite_ch1_rvalid(rvalid[0]),
        .m_axi_lite_ch2_awaddr(awaddr[1]),
        .m_axi_lite_ch2_awvalid(awvalid[1]),
        .m_axi_lite_ch2_awready(awready[1]),
        .m_axi_lite_ch2_wdata(wdata[1]),
        .m_axi_lite_ch2_wstrb(wstrb[1]),
        .m_axi_lite_ch2_wvalid(wvalid[1]),
        .m_axi_lite_ch2_wready(wready[1]),
        .m_axi_lite_ch2_bresp(bresp[1]),
        .m_axi_lite_ch2_bready(bready[1]),
        .m_axi_lite_ch2_bvalid(bvalid[1]),
        .m_axi_lite_ch2_araddr(araddr[1]),
        .m_axi_lite_ch2_arvalid(arvalid[1]),
        .m_axi_lite_ch2_arready(arready[1]),
        .m_axi_lite_ch2_rdata(rdata[1]),
        .m_axi_lite_ch2_rresp(rresp[1]),
        .m_axi_lite_ch2_rready(rready[1]),
        .m_axi_lite_ch2_rvalid(rvalid[1])
    );

    // The adapter must reject traffic until the traffic generator has
    // finished both channel sequences and all status checks have passed.
    wire [7:0] camera_status;
    wire fault;
    scu200_camera_isp adapter(
        .clk(clk), .reset(!resetn), .isp_status(status), .isp_done(done),
        .raw_data(24'b0), .raw_valid(1'b0), .raw_sof(1'b0), .raw_eol(1'b0),
        .raw_dest(10'b0), .bayer_ready(1'b1),
        .word_valid(1'b0), .word_sof(1'b0), .word_eol(1'b0),
        .video_status(camera_status), .word_fault(fault)
    );
    integer cycles=0;
    always @(posedge clk) begin
        cycles=cycles+1;
        if (!done && camera_status[6]) $fatal(1,"Early camera release");
        if(cycles>20000) $fatal(1,"Timed out waiting for the ROM program");
    end

`ifdef REAL_CTRL
    wire [15:0] width[0:1],height[0:1],phase,k11;
    wire [7:0] csc_format;
    wire start[0:1];
    wire [31:0] csc_rdata;
    reg flip;
    always @(posedge clk) begin
        if (!resetn) flip<=0;
        else if (arready[1] && arvalid[1]) flip<=mismatch && araddr[1]==32'h10020;
    end
    assign rdata[1]=csc_rdata ^ {31'd0,flip};
    `BAYER_CONTROL bayer_ctrl (
        .ACLK(clk), .ARESET(!resetn), .ACLK_EN(1'b1),
        .AWADDR(awaddr[0][5:0]), .AWVALID(awvalid[0]), .AWREADY(awready[0]),
        .WDATA(wdata[0]), .WSTRB(wstrb[0]), .WVALID(wvalid[0]), .WREADY(wready[0]),
        .BRESP(bresp[0]), .BVALID(bvalid[0]), .BREADY(bready[0]),
        .ARADDR(araddr[0][5:0]), .ARVALID(arvalid[0]), .ARREADY(arready[0]),
        .RDATA(rdata[0]), .RRESP(rresp[0]), .RVALID(rvalid[0]), .RREADY(rready[0]),
        .ap_ready(1'b0), .ap_idle(1'b1), .ap_done(1'b0), .ap_start(start[0]),
        .width(width[0]), .height(height[0]), .bayer_phase(phase)
    );
    `CSC_CONTROL csc_ctrl (
        .ACLK(clk), .ARESET(!resetn), .ACLK_EN(1'b1),
        .AWADDR(awaddr[1][8:0]), .AWVALID(awvalid[1]), .AWREADY(awready[1]),
        .WDATA(wdata[1]), .WSTRB(wstrb[1]), .WVALID(wvalid[1]), .WREADY(wready[1]),
        .BRESP(bresp[1]), .BVALID(bvalid[1]), .BREADY(bready[1]),
        .ARADDR(araddr[1][8:0]), .ARVALID(arvalid[1]), .ARREADY(arready[1]),
        .RDATA(csc_rdata), .RRESP(rresp[1]), .RVALID(rvalid[1]), .RREADY(rready[1]),
        .ap_ready(1'b0), .ap_idle(1'b1), .ap_done(1'b0), .ap_start(start[1]),
        .width(width[1]), .height(height[1]), .OutVideoFormat(csc_format), .K11(k11)
    );
`endif
    genvar n;
    generate for (n=0;n<2;n=n+1) begin: target
`ifdef REAL_CTRL
        integer wr, rd;
        always @(posedge clk) begin
            if (!resetn) begin wr<=0; rd<=0; end
            else begin
                if (bready[n] && bvalid[n]) wr<=wr+1;
                if (rready[n] && rvalid[n]) rd<=rd+1;
            end
        end
`else
        reg [31:0] words [0:63];
        reg have_aw,have_w;
        reg [31:0] pending_data;
        reg [5:0] index;
        integer wr, rd, j;
        assign awready[n]=resetn && !have_aw && !bvalid[n] && cycles%4!=n;
        assign wready[n]=resetn && !have_w && !bvalid[n] && cycles%5!=n+2;
        assign arready[n]=resetn && !rvalid[n] && cycles%6!=n;
        assign bresp[n]=0;
        assign rresp[n]=0;
        always @(posedge clk) begin
            if(!resetn) begin
                have_aw<=0; have_w<=0; bvalid[n]<=0; rvalid[n]<=0;
                wr<=0; rd<=0;
                for(j=0;j<64;j=j+1) words[j]<=32'hdeadbeef;
            end else begin
                if(awvalid[n] && awready[n]) begin
                    if(awaddr[n][31:16]!==16'(n) || awaddr[n][15:0]>16'h128 || awaddr[n][2:0]!=0)
                        $fatal(1,"Channel %d invalid AWADDR %h",n,awaddr[n]);
                    index<=awaddr[n][8:3];
                    have_aw<=1;
                end
                if(wvalid[n] && wready[n]) begin
                    if(wstrb[n]!==4'hf) $fatal(1,"Partial write");
                    have_w<=1;
                    pending_data<=wdata[n];
                end
                if(have_w && have_aw) begin
                    words[index]<=pending_data;
                    have_aw<=0; have_w<=0; bvalid[n]<=1;
                    wr<=wr+1;
                end
                if(bvalid[n] && bready[n]) bvalid[n]<=0;
                if(arvalid[n] && arready[n]) begin
                    if(araddr[n][31:16]!==16'(n)) $fatal(1,"Channel %d invalid ARADDR",n);
                    rvalid[n]<=1;
                    rdata[n]<=words[araddr[n][8:3]] ^ (mismatch && araddr[n]==32'h10020 ? 32'h1 : 0);
                    rd<=rd+1;
                end
                if(rvalid[n] && rready[n]) rvalid[n]<=0;
            end
        end
`endif
    end endgenerate

    task automatic run_program(input integer bad);
        begin
            resetn=0; mismatch=bad;
            repeat(16) @(negedge clk);
            if(done!==0) $fatal(1,"Reset failed");
            resetn=1;
            while(done!==1) @(negedge clk);
            $display("readback_error=%d status=%h Bayer W/R=%0d/%0d CSC W/R=%0d/%0d",
                     bad,status,target[0].wr,target[0].rd,target[1].wr,target[1].rd);
            if (camera_status[6] !== !bad || fault !== bad[0])
                $fatal(1,"Adapter did not apply ISP readback status");
            if (bad) begin
                if(status[1:0]!==2'b10 || target[0].wr!=3 || target[1].wr!=36)
                    $fatal(1,"Readback failure did not prevent startup");
            end else begin
                if(status[1:0]!==2'b01 || target[0].wr!=4 || target[1].wr!=37 ||
                   target[0].rd!=4 || target[1].rd!=9 ||
`ifdef REAL_CTRL
                   !start[0] || !start[1] || width[0]!==1920 || width[1]!==1920 ||
                   height[0]!==1080 || height[1]!==1080 || k11!==745 ||
                   phase!==0 || csc_format!==2) $fatal(1,"Incorrect HLS control registers");
`else
                   target[0].words[0]!==32'h81 || target[1].words[0]!==32'h81 ||
                   target[0].words[2]!==1920 || target[0].words[3]!==1080 ||
                   target[0].words[5]!==0 || target[1].words[3]!==2 ||
                   target[1].words[4]!==1920 || target[1].words[5]!==1080 ||
                   target[1].words[10]!==745 || target[1].words[13]!==-411 ||
                   target[1].words[19]!==264 || target[1].words[20]!==2056 ||
                   target[1].words[33]!==264 || target[1].words[34]!==2056 ||
                   target[1].words[37]!==3840) $fatal(1,"Incomplete ISP setup");
`endif
            end
        end
    endtask
    initial begin
        run_program(0);
        run_program(1);
        run_program(0);
        $display("PASS real ATG two-channel program, failed readback and local reset recovery");
        $finish;
    end
endmodule
