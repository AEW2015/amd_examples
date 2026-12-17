`timescale 1ns / 1ps
// Drive the camera-facing adapter and the FIFO-facing packer independently.
// Full-width lines exercise both crops. SOF markers stand in for the delayed
// output of the two catalog video blocks, which are absent in this unit test.
module verify #(parameter RAW10=0);
    reg clk = 0; always #5 clk = !clk;
    reg reset = 1;
    reg [23:0] raw_data=0;
    reg raw_valid=0,raw_sof=0,raw_eol=0,bayer_ready=1;
    wire raw_ready,bayer_sof,bayer_eol,bayer_valid;
    wire [23:0] bayer_data;
    reg isp_done=0;
    reg [31:0] isp_status=0;
    wire [7:0] video_status;
    wire [63:0] word_frame_id,word_capture_ticks;
    wire word_fault,word_metadata_valid,word_valid,word_sof,word_eol;
    wire [31:0] word_data;
    reg [71:0] yuv_data=0;
    reg yuv_valid=0,yuv_sof=0,yuv_eol=0;
    scu200_camera_isp #(.RAW10(RAW10)) dut (
      .clk(clk),.reset(reset),.raw_data(raw_data),.raw_valid(raw_valid),
      .raw_sof(raw_sof),.raw_eol(raw_eol),.raw_ready(raw_ready),.raw_dest(10'd0),
      .bayer_ready(bayer_ready),.bayer_valid(bayer_valid),.bayer_data(bayer_data),
      .bayer_sof(bayer_sof),.bayer_eol(bayer_eol),
      .isp_done(isp_done),.isp_status(isp_status),
      .word_valid(word_valid),.word_sof(word_sof),.word_eol(word_eol),
      .video_status(video_status),.word_frame_id(word_frame_id),
      .word_capture_ticks(word_capture_ticks),.word_metadata_valid(word_metadata_valid),.word_fault(word_fault)
    );
    scu200_yuyv_pack pack(
      .clk(clk),.reset(reset),.yuv_valid(yuv_valid),.yuv_sof(yuv_sof),
      .yuv_eol(yuv_eol),.yuv_data(yuv_data),
      .yuv_keep(9'h1ff),.yuv_strb(9'h1ff),.yuv_id(1'b0),.yuv_dest(1'b0),
      .word_valid(word_valid),.word_data(word_data),.word_sof(word_sof),.word_eol(word_eol)
    );

    integer wheel=0;
    always @(posedge clk) wheel <= reset ? 0 : wheel+1;
    // 2028 pixels on both J31 and J26, two pixels per clock.
    integer pass,row,pairnum,count,accepted,stamp;
    localparam NP = 1014;
    initial begin
      repeat(5) @(negedge clk);reset=0;
      // A successful setup midway through a line can only enable the next SOF.
      for(pairnum=0;pairnum<NP;pairnum=pairnum+1) begin
        @(negedge clk);
        raw_valid=1; raw_sof=pairnum==0; raw_eol=pairnum==NP-1;
        if (pairnum==48) begin isp_done=1; isp_status=1; end
        #1;
        if(bayer_valid || !raw_ready) $fatal(1,"accepted partial frame during setup");
      end
      if(!video_status[6]) $fatal(1,"startup rejected");
      for(pass=0;pass<2;pass=pass+1) begin
        for(row=0;row<4;row=row+1) begin
          count=0;
          for(pairnum=0;pairnum<NP;pairnum=pairnum+1) begin
            accepted=0;
            while(!accepted) begin
              @(negedge clk);
              bayer_ready=(wheel%7 != 0);
              raw_valid=1; raw_sof=row==0 && pairnum==0; raw_eol=pairnum==NP-1;
              raw_data=RAW10 ? {4'h0,10'h3fe,10'h100} : {12'h123,12'h0fe};
              #1;
              if(raw_sof) stamp=wheel;
              if(bayer_valid && bayer_ready) begin
                if(word_fault) $fatal(1,"fault");
                if(bayer_data!==(RAW10 ? 24'hff8400 : 24'h023000)) $fatal(1,"data");
                if(bayer_sof!==(row==0 && count==0) || bayer_eol!==(count==959)) $fatal(1,"boundary");
                if(pairnum!=count+27) $fatal(1,"crop");
                count=count+1;
              end
              accepted=raw_ready;
            end
          end
          if(count!=960) $fatal(1,"wrong length");
          @(negedge clk); raw_valid=0;raw_sof=0; raw_eol=0;
          if(row==0) begin
            yuv_data={24'hffffff,12'haaf,12'hbb3,12'hcc1,12'hdd0};
            yuv_valid=1;yuv_sof=1;yuv_eol=0;
            @(negedge clk);
            if(!word_metadata_valid || word_frame_id!==pass+2 || word_capture_ticks!==stamp) $fatal(1,"metadata mismatch");
            if(!word_valid || !word_sof || word_eol || word_data!==32'haabbccdd) $fatal(1,"wrong YUYV");
            yuv_valid=0;yuv_sof=0;
            @(negedge clk); if(word_metadata_valid) $fatal(1,"metadata queue not popped");
          end
        end
      end

      // Corrupt a line, then reset and simulate a failed register check.
      @(negedge clk);raw_valid=1;raw_sof=1;raw_eol=1;
      @(negedge clk);if(!word_fault) $fatal(1,"short line accepted");
      raw_valid=0;raw_sof=0;raw_eol=0;reset=1; isp_done=0; isp_status=0;
      repeat(5) @(negedge clk);reset=0;
      isp_done=1; isp_status=2;
      repeat(60) begin
        @(negedge clk); raw_valid=1; raw_sof=wheel==1;
        #1;
        if(!word_fault || video_status[6] || bayer_valid) $fatal(1,"ATG readback error ignored");
      end
      $display("ISP PASS RAW10=%0d ATG gating, 2x4 cropped lines with stalls, YUYV, metadata, line/AXI errors",RAW10); $finish;
    end
    initial #1000000 $fatal(1,"timeout");
endmodule
