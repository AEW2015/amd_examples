`timescale 1ns/1ps
// Feed all three writers simultaneously. The AXI sinks stall AW and W separately,
// delay responses, check byte strobes and compare every accepted Y, U and V byte.
module writers_tb;
    localparam WIDTH=48, HEIGHT=4, CODED=6, YP=64, CP=32, STRIDE=4096;
    localparam U=YP*CODED, V=U+CP*CODED/2, END_BYTES=V+CP*CODED/2;
    localparam [63:0] BASE=64'hb0000000;
    reg clk=0, reset=1;
    always #4 clk=~clk;
    reg word_valid=0, word_sof=0, word_eol=0, word_fault=0, word_metadata_valid=1;
    reg [63:0] frame_id=0;
    reg [31:0] sample=0;
    reg bus_error=0, stale_completion=0;
    wire [128:0] request[0:2];
    wire [65:0] completion[0:2], allocation[0:2];
    wire [31:0] preallocation_drops[0:2];
    wire [95:0] admission_drops, rejected_frames, stale_writes;
    wire [31:0] stale_raw;
    reg job_ready=0, raw_done=0, raw_slot=0;
    reg [1:0] raw_camera=0;
    reg [63:0] raw_token=0;
    wire job_valid, job_slot;
    wire [1:0] job_camera;
    wire [63:0] job_token, job_frame_id, job_ticks;
    integer cycles=0;
    always @(posedge clk) begin
        cycles<=cycles+1;
        if (cycles==12000) $fatal(1,"timeout at frame %0d", frame_id);
    end

    camera_frame_pool pool (
        .clk, .reset,
        .j31_request(request[0]), .j26_request(request[1]), .dvp_request(request[2]),
        .j31_allocation(allocation[0]), .j26_allocation(allocation[1]), .dvp_allocation(allocation[2]),
        .j31_completion(completion[0]), .j26_completion(completion[1]), .dvp_completion(completion[2]),
        .job_valid, .job_ready, .job_camera, .job_slot, .job_token, .job_frame_id, .job_ticks,
        .raw_done, .raw_camera, .raw_slot, .raw_token,
        .admission_drops, .rejected_frames, .stale_writes, .stale_raw
    );

    for (genvar camera=0; camera<3; camera++) begin : source
        localparam [63:0] CAMERA_BASE=BASE+2*camera*STRIDE;
        localparam [1:0] CAM=camera;
        wire [63:0] id=frame_id+CAM, ticks=64'h9876543210000000+id;
        wire [65:0] done;
        assign completion[CAM] = stale_completion ? {2'b11,64'd0} : done;
        wire [63:0] awaddr;
        wire [7:0] awlen;
        wire [2:0] awsize;
        wire [1:0] awburst;
        wire [255:0] wdata;
        wire [31:0] wstrb;
        wire awvalid, wvalid, wlast, bready;
        wire awready=(cycles+CAM)%4==0;
        wire wready=(cycles+CAM)%5<=2;
        integer outstanding=0;
        wire bvalid=outstanding!=0 && cycles%7==1;
        wire [1:0] bresp=bus_error ? 2'b10 : 2'b00;
        camera_i420_writer #(
            .WIDTH(WIDTH), .HEIGHT(HEIGHT), .CODED_HEIGHT(CODED), .Y_PITCH(YP), .C_PITCH(CP),
            .CAMERA_BASE(CAMERA_BASE), .SLOT_STRIDE(STRIDE), .INPUT_DEPTH(128),
            .FRAME_TIMEOUT_CYCLES(500)
        ) writer (
            .clk, .reset, .word_valid, .word_sof, .word_eol, .word_fault, .word_metadata_valid,
            .word_data(sample+CAM*32'h01010101), .word_frame_id(id), .word_ticks(ticks),
            .request(request[CAM]), .allocation(allocation[CAM]), .completion(done),
            .preallocation_drops(preallocation_drops[CAM]),
            .awsize, .awburst, .awaddr, .awlen, .awvalid, .awready,
            .wdata, .wstrb, .wlast, .wvalid, .wready, .bresp, .bvalid, .bready
        );

        // Each AXI request is a single 32-byte beat. An address may follow its data.
        reg have_aw=0, have_w=0;
        reg [63:0] addr, start_addr, token;
        reg [255:0] data;
        reg [31:0] mask;
        reg [END_BYTES-1:0] written;
        integer bytes, pos, x, y, expected, serial=0;
        reg held_aw=0, held_w=0;
        reg [63:0] old_addr;
        reg [255:0] old_data;
        reg [31:0] old_mask;
        always @(posedge clk) if (!reset) begin
            if (request[CAM][128] && request[CAM] !== {1'b1,id,ticks})
                $fatal(1,"CAM %0d metadata wiring",CAM);
            if (allocation[CAM][65]) begin
                if (allocation[CAM][63:0] !== {32'd1,CAM,serial[29:0]})
                    $fatal(1,"CAM %0d allocated token",CAM);
                serial=serial+1;
                token=allocation[CAM][63:0];
                start_addr=CAMERA_BASE+(allocation[CAM][64]?STRIDE:0);
                bytes=0;
                written=0;
            end
            if (held_aw && (!awvalid || awaddr!==old_addr)) $fatal(1,"AW changed under stall");
            if (held_w && (!wvalid || wdata!==old_data || wstrb!==old_mask))
                $fatal(1,"W changed under stall");
            held_aw=awvalid && !awready;
            held_w=wvalid && !wready;
            old_addr=awaddr;
            old_data=wdata;
            old_mask=wstrb;
            if (done[65]) begin
                if (outstanding || have_aw || have_w || awvalid || wvalid || done[63:0]!==token)
                    $fatal(1,"CAM %0d early completion or token mismatch",CAM);
                if (done[64] && bytes!=WIDTH*CODED*3/2)
                    $fatal(1,"CAM %0d wrong frame length %0d",CAM,bytes);
            end
            if (awvalid && awready) begin
                if (have_aw || awlen!==0 || awsize!==5 || awburst!==1 || awaddr[4:0]!==0)
                    $fatal(1,"AW protocol");
                addr=awaddr;
                have_aw=1;
            end
            if (wvalid && wready) begin
                if (have_w || !wlast || !wstrb || ^wstrb===1'bx) $fatal(1,"W protocol");
                data=wdata;
                mask=wstrb;
                have_w=1;
            end
            if (have_aw && have_w) begin
                for(integer i=0;i<32;i++) if(mask[i]) begin
                    if(addr<start_addr || addr+i>=start_addr+END_BYTES) $fatal(1,"slot bounds");
                    pos=addr-start_addr+i;
                    if (written[pos]) $fatal(1,"duplicate byte offset %0d",pos);
                    written[pos]=1;
                    bytes=bytes+1;
                    if (pos<U) begin
                        x=pos%YP;
                        y=pos/YP;
                        if(x>=WIDTH) $fatal(1,"Y pitch gap");
                        expected=y<HEIGHT ? y*WIDTH+x+CAM : 128;
                    end else begin
                        x=(pos-U)%CP;
                        y=((pos-U)%(CP*CODED/2))/CP;
                        if(x>=WIDTH/2) $fatal(1,"chroma pitch gap");
                        // Cb/Cr change by 11 per row. Round the vertical mean up.
                        expected=y<HEIGHT/2 ? (pos<V?20:120)+22*y+x+6+CAM : 128;
                    end
                    if(data[i*8+:8]!==expected[7:0])
                        $fatal(1,"CAM %0d byte %0d got %h expected %h",CAM,pos,data[i*8+:8],expected[7:0]);
                end
                have_aw=0;
                have_w=0;
            end
            // Account for a possible simultaneous issue and response.
            outstanding <= outstanding +
                ((awvalid && awready || wvalid && wready) && !have_aw && !have_w)
                - (bvalid && bready);
            if(bvalid && !bready) $fatal(1,"response not accepted");
        end
    end

    task automatic idle(input integer count);
        repeat(count) @(negedge clk);
    endtask
    // mode 0 complete, 1 truncated line, 2 input fault, 3 missing tail, 4 only SOF.
    task automatic send_frame(input integer id, input integer mode);
        integer n;
        begin
            frame_id=id;
            n=mode==0 ? WIDTH*HEIGHT/2 : mode==4 ? 1 : WIDTH+4;
            for(integer i=0; i<n; i++) begin
                word_valid=1;
                word_sof=(i==0);
                word_eol=(i%(WIDTH/2)==WIDTH/2-1) || (i==n-1 && mode==1);
                word_fault=(i==n-1 && mode==2);
                sample[7:0]=2*i;
                sample[23:16]=2*i+1;
                sample[15:8]=20+(i/(WIDTH/2))*11+i%(WIDTH/2);
                sample[31:24]=120+(i/(WIDTH/2))*11+i%(WIDTH/2);
                stale_completion=(i==2 && id==100);
                idle(1);
            end
            word_valid=0;
            word_sof=0;
            word_eol=0;
            word_fault=0;
        end
    endtask
    reg [63:0] leases[0:2][0:1];
    task automatic collect(input integer id, input bit slot, input integer serial);
        reg [2:0] seen;
        reg [1:0] cam;
        reg [63:0] token;
        begin
            seen=0;
            repeat(3) begin
                while(!job_valid) idle(1);
                cam=job_camera;
                token=job_token;
                idle(3);
                if(!job_valid || job_camera!==cam || job_slot!==slot || seen[cam] ||
                   job_token!==token || token!=={32'd1,cam,serial[29:0]} ||
                   job_frame_id!==id+cam || job_ticks!==64'h9876543210000000+id+cam)
                    $fatal(1,"job metadata, order or stall error (camera %0d, id %0d)",cam,id);
                leases[cam][slot]=token;
                seen[cam]=1;
                job_ready=1;
                idle(1);
                job_ready=0;
            end
            if(seen!==3'b111) $fatal(1,"missing camera");
        end
    endtask
    task automatic return_slot(input integer cam, input bit slot, input bit stale);
        begin
            raw_done=1;
            raw_camera=cam;
            raw_slot=slot;
            raw_token=leases[cam][slot]+stale;
            idle(1);
            raw_done=0;
        end
    endtask
    task automatic reject(input integer count);
        begin
            while(rejected_frames!=={3{count[31:0]}}) begin
                if(job_valid) $fatal(1,"bad frame published");
                idle(1);
            end
            idle(12);
            if(job_valid) $fatal(1,"rejected frame queued");
        end
    endtask

    initial begin
        idle(8);
        reset=0;
        idle(5);
        word_metadata_valid=0;
        send_frame(50,4);
        word_metadata_valid=1;
        idle(4);
        for(integer c=0;c<3;c++) if(preallocation_drops[c]!==1) $fatal(1,"missing metadata accepted");
        send_frame(100,0);
        collect(100,0,0);
        if(stale_writes!=={3{32'd1}}) $fatal(1,"stale completions accepted");
        send_frame(200,0);
        collect(200,1,1);
        return_slot(0,0,1);
        send_frame(250,4);
        idle(5);
        if(stale_raw!==1 || admission_drops!=={3{32'd1}}) $fatal(1,"lease violation");
        for(integer c=0;c<3;c++) return_slot(c,0,0);
        send_frame(300,1);
        reject(1);
        send_frame(400,2);
        reject(2);
        send_frame(500,3);
        reject(3);
        bus_error=1;
        send_frame(600,0);
        reject(4);
        bus_error=0;
        send_frame(700,0);
        collect(700,0,6);
        for(integer c=0;c<3;c++) begin
            return_slot(c,0,0);
            return_slot(c,1,0);
        end
        idle(5);
        if(job_valid || stale_raw!==1 || stale_writes!=={3{32'd1}} ||
           rejected_frames!=={3{32'd4}} || admission_drops!=={3{32'd1}})
            $fatal(1,"final counters");
        $display("WRITERS_PASS 3 concurrent writers, 9 good frames, 12 rejects, AXI stalls, slot exhaustion, stale tokens, recovery");
        $finish;
    end
endmodule
