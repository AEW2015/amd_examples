`timescale 1ns/1ps

module reader_tb;
    bit clk, passed;
    always #4 clk = !clk;
    bit reset = 1, host_bme, cal_done_async, job_valid;
    wire resetn = !reset;
    bit [1:0] job_camera;
    bit job_slot;
    bit [63:0] job_token, job_frame_id;
    wire [1:0] release_camera, raw_camera;
    wire [63:0] release_token;
    wire release_slot, release_valid, job_ready, enable;
    wire [31:0] raw_frame_id;
    wire [255:0] raw_data;
    wire raw_valid, raw_last, raw_abort, error;
    bit raw_ready, raw_frame_done, raw_error, raw_transport_reset;

    wire [71:0] cmd_data;
    wire [7:0] status_data;
    wire [255:0] line_data, dma_data;
    wire [31:0] line_keep, dma_keep;
    wire cmd_valid, cmd_ready, status_valid, status_ready, status_keep, status_last;
    wire line_valid, line_ready, line_last, dma_valid, dma_ready, dma_last;
    wire [31:0] araddr;
    wire [7:0] arlen;
    wire [2:0] arsize;
    wire [1:0] arburst;
    wire arvalid, rready, mm2s_err;
    bit rvalid, rlast;
    bit [1:0] rresp;
    bit [255:0] rdata;
    int cycles, left, ptr, total, commands, status_count, expected_base;
    bit inject, stop_in_row, abort_seen;
    wire arready = resetn && !left && !rvalid && (cycles%7 != 0);

    scu200_raw_preview_reader dut (.*);
    dram_to_stream mover (
        .m_axi_mm2s_aclk(clk), .m_axis_mm2s_cmdsts_aclk(clk),
        .m_axi_mm2s_aresetn(resetn), .m_axis_mm2s_cmdsts_aresetn(resetn),
        .s_axis_mm2s_cmd_tdata(cmd_data), .s_axis_mm2s_cmd_tvalid(cmd_valid),
        .s_axis_mm2s_cmd_tready(cmd_ready), .m_axis_mm2s_sts_tdata(status_data),
        .m_axis_mm2s_sts_tlast(status_last), .m_axis_mm2s_sts_tkeep(status_keep),
        .m_axis_mm2s_sts_tvalid(status_valid), .m_axis_mm2s_sts_tready(status_ready),
        .m_axi_mm2s_araddr(araddr), .m_axi_mm2s_arlen(arlen), .m_axi_mm2s_arsize(arsize),
        .m_axi_mm2s_arburst(arburst), .m_axi_mm2s_arready(arready), .m_axi_mm2s_arvalid(arvalid),
        .m_axi_mm2s_rdata(rdata), .m_axi_mm2s_rvalid(rvalid), .m_axi_mm2s_rready(rready),
        .m_axi_mm2s_rlast(rlast), .m_axi_mm2s_rresp(rresp), .mm2s_err(mm2s_err),
        .m_axis_mm2s_tvalid(dma_valid), .m_axis_mm2s_tready(dma_ready),
        .m_axis_mm2s_tdata(dma_data), .m_axis_mm2s_tkeep(dma_keep), .m_axis_mm2s_tlast(dma_last)
    );
    rows row_fifo (
        .s_axis_aclk(clk), .s_axis_aresetn(resetn),
        .s_axis_tvalid(dma_valid), .s_axis_tready(dma_ready), .s_axis_tdata(dma_data),
        .s_axis_tkeep(dma_keep), .s_axis_tlast(dma_last),
        .m_axis_tvalid(line_valid), .m_axis_tready(line_ready), .m_axis_tdata(line_data),
        .m_axis_tkeep(line_keep), .m_axis_tlast(line_last)
    );
    // Deterministic memory contents distinguish every 32-bit location.
    function automatic [255:0] content(input int addr);
        for (int i=0;i<8;i++) content[i*32+:32] = (addr+4*i)^32'h753bd8ad;
    endfunction
    function automatic int offset(input int n);
        if (n<65280) return (n/60)*2048 + (n%60)*32;
        else if (n<81600) return 1088*2048 + ((n-65280)/30)*1024 + ((n-65280)%30)*32;
        else return 1088*2048 + 544*1024 + ((n-81600)/30)*1024 + ((n-81600)%30)*32;
    endfunction
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if ((stop_in_row && cycles>1500) || (inject && cycles>3000) || cycles > 1200000)
            $fatal(1,"timeout state=%d status=%h err=%b lines=%d beats=%d",dut.state,status_data,mm2s_err,commands,total);
        raw_ready <= cycles%9 > 2;
        if (arready && arvalid) begin
            if (arburst!=1 || arsize!=5 || arlen>15 || araddr[4:0]!=0 ||
                araddr[11:0]+32*(arlen+1)>4096) $fatal(1,"AXI protocol error");
            left <= arlen+1;
            ptr <= araddr;
        end
        if (rvalid && rready) rvalid <= 0;
        if (left>0 && (!rvalid || rready) && cycles%5!=2) begin
            left <= left-1;
            rdata <= content(ptr);
            rvalid <= 1;
            rlast <= left==1;
            rresp <= inject && ptr==expected_base+32 ? 2'b10 : 0;
            ptr <= ptr+32;
        end
        if (raw_abort) abort_seen <= 1;
        if (cmd_valid && cmd_ready) begin
            if (cmd_data[71:64] !== {4'b0,commands[3:0]} ||
                cmd_data[63:32] !== expected_base+offset(total) ||
                cmd_data[31:0] !== (commands<1088 ? 32'h40800780 : 32'h408003C0))
                $fatal(1,"Incorrect DMA command %h on row %d",cmd_data,commands);
            commands <= commands+1;
        end
        if (status_valid && status_ready) status_count <= status_count+1;
        if (raw_valid && raw_ready) begin
            if (inject || stop_in_row || raw_camera!==job_camera+2'd1 || raw_frame_id!==job_frame_id[31:0] ||
                raw_data!==content(expected_base+offset(total)) || raw_last!==(total==97919))
                $fatal(1,"data mismatch beat %d got %h expected %h", total,raw_data,content(expected_base+offset(total)));
            total <= total+1;
        end
        if (release_valid && (release_camera!==job_camera || release_token!==job_token ||
            release_slot!==job_slot || rvalid || left || cmd_valid || line_valid))
            $fatal(1,"wrong token or early release");
    end
    task automatic submit(input int camera, input int bank);
        @(negedge clk);
        total=0; commands=0; status_count=0; abort_seen=0;
        expected_base=32'hb0000000+camera*8388608+bank*4194304;
        job_camera=camera; job_slot=bank;
        job_token=job_token+71; job_frame_id=job_frame_id+312;
        job_valid=1;
        do @(posedge clk); while(!job_ready);
        @(negedge clk); job_valid=0;
    endtask
    initial begin
        repeat(30) @(negedge clk);
        reset=0;
        repeat(15) @(negedge clk);
        if (job_ready) $fatal(1,"premature ready");
        cal_done_async=1; host_bme=1;
        stop_in_row=1;
        submit(0,0);
        wait(rvalid);
        @(negedge clk); raw_transport_reset=1;
        repeat(3) @(negedge clk); raw_transport_reset=0;
        wait(release_valid);
        @(negedge clk);
        if (total || !abort_seen || commands!=1 || status_count!=1) $fatal(1,"reset did not drain");
        $display("HOST_ABORT_PASS");
        stop_in_row=0;
        inject=1;
        submit(1,0);
        wait(release_valid);
        @(negedge clk);
        if (total || !abort_seen || commands!=1 || status_count!=1) $fatal(1,"bad response forwarded");
        $display("SLVERR_PASS");
        inject=0;
        submit(2,1);
        wait(total==97920);
        repeat(17) begin @(negedge clk); if (release_valid) $fatal(1,"early completion"); end
        raw_frame_done=1;
        @(negedge clk); raw_frame_done=0;
        wait(release_valid);
        @(negedge clk);
        if (abort_seen || commands!=2176 || status_count!=2176) $fatal(1,"row count");
        $display("I420_PASS bytes=%0d rows=%0d cycles=%0d",total*32,commands,cycles);
        passed=1;
        #20; $finish;
    end
endmodule
