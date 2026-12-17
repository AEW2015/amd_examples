`timescale 1ns/1ps
// Synthetic endpoint accepts write TLPs and responds to the readback fences.
// Each local frame crosses a PCR1 record boundary in the middle of a 256-bit beat.
module transport_tb #(parameter integer FRAME_BYTES=2048);
    localparam WORDS=FRAME_BYTES/32;
    localparam RECORDS=3*((FRAME_BYTES+1007)/1008)+1;
    logic pcie_clk=0, network_init_clk=0, rx_clk=0;
    always #4 pcie_clk=~pcie_clk;
    always #5 network_init_clk=~network_init_clk;
    initial begin #2; forever #4 rx_clk=~rx_clk; end
    logic pcie_reset=1,bme=0,recovery_request=0,requester_link_reset=0;
    logic [7:0] rx_data=0;
    logic rx_dv=0,rx_er=0;
    logic [255:0] raw_data=0;
    logic raw_valid=0,raw_last=0,raw_abort=0;
    logic [31:0] raw_frame_id=0;
    logic [1:0] raw_camera=0;
    logic [255:0] cq_data=0,rc_data=0;
    logic [7:0] cq_keep=0,rc_keep=0;
    logic [87:0] cq_user=0;
    logic [74:0] rc_user=0;
    logic cq_valid=0,cq_last=1,rc_valid=0,rc_last=1;
    logic rq_ready=1,cc_ready=1;
    wire [255:0] rq_data,cc_data;
    wire [7:0] rq_keep,cc_keep;
    wire [61:0] rq_user;
    wire [32:0] cc_user;
    wire cq_ready,rc_ready,rq_valid,rq_last,cc_valid,cc_last;
    wire mdio,mdc,phy_reset_n,raw_ready,raw_frame_done,raw_error,raw_transport_reset,recovery_ack;
    wire j17_write_clk, j17_write_en, j17_read_clk, j17_read_en;
    wire [0:0] j17_write_we;
    wire [12:0] j17_write_addr;
    wire [10:0] j17_read_addr;
    wire [63:0] j17_write_data;
    wire [255:0] j17_read_data;
    scu200_native_network_transport dut(.*);
    `J17_MEMORY j17_memory (
        .clka(j17_write_clk), .ena(j17_write_en), .wea(j17_write_we),
        .addra(j17_write_addr), .dina(j17_write_data),
        .clkb(j17_read_clk), .enb(j17_read_en), .addrb(j17_read_addr), .doutb(j17_read_data)
    );
    defparam dut.application.local_raw.FRAME_BYTES=FRAME_BYTES;

    logic [7:0] samples [0:1049];
    task automatic send_pixels(input integer cam);
        begin
            for(integer i=0;i<WORDS;i++) begin
                @(negedge pcie_clk);
                raw_camera=cam;
                raw_frame_id=32'h12340000+cam;
                raw_valid=1;
                raw_last=(i==WORDS-1);
                for(integer j=0;j<32;j++) raw_data[j*8+:8]=cam+i*32+j;
                @(posedge pcie_clk);
                while(!raw_ready) @(posedge pcie_clk);
            end
            @(negedge pcie_clk);
            raw_valid=0;
            raw_last=0;
            wait(raw_frame_done);
        end
    endtask
    task automatic send_packet(input integer good);
        begin
            for(integer i=0;i<1050;i++) begin
                @(negedge rx_clk);
                rx_dv=1;
                rx_data=samples[i]^((!good&&i==1049)?1:0);
            end
            @(negedge rx_clk);
            rx_dv=0;
            rx_data=0;
            repeat (12) @(negedge rx_clk);
        end
    endtask
    task automatic host(input bit write,input integer index,input logic [31:0] value);
        begin
            @(negedge pcie_clk);
            cq_data=0;
            cq_data[8:2]=index;
            cq_data[74:64]=1;
            cq_data[78:75]=write;
            cq_data[159:128]=value;
            cq_user=15;
            cq_valid=1;
            cq_keep=write?8'h1f:8'h0f;
            @(posedge pcie_clk);
            while(!cq_ready) @(posedge pcie_clk);
            @(negedge pcie_clk);
            cq_valid=0;
            if(!write&&(!cc_valid || cc_data[127:96]!==value))
                $fatal(1,"BAR mismatch at %0d got=%h expected=%h",index,cc_data[127:96],value);
        end
    endtask
    integer cycles=0,fences=0,beats=0;
    logic [31:0] fence_data;
    logic tail=0, save_records=0, corrupt_reply=0, hold_reply=0, pending_reply=0;
    logic stalled=0;
    logic [326:0] offered;
    integer fd;
    always @(posedge pcie_clk) begin
        cycles<=cycles+1;
        rq_ready<=(cycles%5!=0)&&(cycles%11!=0);
        rc_valid<=0;
        if (stalled && (!rq_valid || {rq_last,rq_data,rq_user,rq_keep} !== offered))
            $fatal(1,"PCIe RQ changed under backpressure");
        stalled<=rq_valid && !rq_ready;
        offered<={rq_last,rq_data,rq_user,rq_keep};
        if (recovery_ack && !save_records) begin
            beats<=0;
            fences<=0;
        end
        if (pending_reply && !hold_reply) begin
            rc_valid<=1;
            pending_reply<=0;
        end
        if(raw_error) $fatal(1,"local packer error");
        // A 4 MiB ring contains 131072 beats. Each memory write spans two
        // requester transfers, the first holding 16 bytes of descriptor.
        if(rq_valid && rq_ready) begin
            if(tail) begin
                if(!rq_last || rq_keep!==8'h0f) $fatal(1,"tail");
                tail<=0;
                if(save_records) $fdisplay(fd,"%032x",rq_data[127:0]);
                beats<=beats+1;
            end else if(!rq_last) begin
                if(rq_data[63:0]!==64'h100000+(beats%131072)*32 || rq_keep!==8'hff || rq_data[78:75]!==1)
                    $fatal(1,"DMA write header");
                if(save_records) $fdisplay(fd,"%032x",rq_data[255:128]);
                fence_data<=rq_data[159:128];
                tail<=1;
            end else begin
                if((beats%32!=0) || rq_data[63:0]!==64'h100000+((beats-1)%131072)*32 || rq_data[78:75]!==0)
                    $fatal(1,"DMA fence");
                rc_user<=75'h1d0000f000;
                rc_data[11:0]<=rq_data[11:0];
                rc_data[30]<=1;
                rc_data[42:32]<=1;
                if(pending_reply) $fatal(1,"overlapping readback fences");
                rc_data[127:96]<=fence_data^{31'd0,corrupt_reply};
                pending_reply<=1;
                rc_keep<=8'h0f;
                fences<=fences+1;
            end
        end
        if(cycles==10000+RECORDS*300) $fatal(1,"timeout fences=%d beats=%d status=%d err=%d",fences,beats,dut.application.control.producer,dut.application.control.fault);
    end
    task automatic enable_ring;
        begin
            host(1,2,32'h100000);
            host(1,3,0);
            host(1,1,1);
        end
    endtask
    task automatic recover;
        begin
            recovery_request=1;
            wait(recovery_ack);
            @(negedge pcie_clk);
            recovery_request=0;
            repeat(12) @(negedge pcie_clk);
            host(0,1,8);
            host(0,4,0);
        end
    endtask
    initial begin
        fd=$fopen("dma.hex","w");
        $readmemh("gmii.hex",samples);
        repeat(12) @(negedge pcie_clk);
        pcie_reset=0;
        bme=1;
        repeat(10) @(negedge pcie_clk);
        // Read the ABI signature and slot count, set a base and enable.
        host(0,0,32'h53434e01);
        host(0,10,4096);
        // A bad readback sets the error flag and never advances the producer.
        enable_ring();
        corrupt_reply=1;
        send_packet(1);
        wait(fences==1);
        repeat(10) @(negedge pcie_clk);
        host(0,1,13);
        host(0,4,0);
        recover();
        corrupt_reply=0;

        // Recovery cannot complete with a readback still owned by the endpoint.
        enable_ring();
        hold_reply=1;
        send_packet(1);
        wait(pending_reply);
        @(negedge pcie_clk);
        recovery_request=1;
        repeat(12) begin
            @(negedge pcie_clk);
            if(recovery_ack || raw_transport_reset)
                $fatal(1,"DMA reset before outstanding RC drained");
        end
        hold_reply=0;
        recover();
        $display("FENCE_PASS corrupt readback rejected, recovery waited for pending RC");

        save_records=1;
        enable_ring();
        fork
            begin send_pixels(1);send_pixels(2);send_pixels(3);end
            begin send_packet(1);send_packet(0);end
            begin
               for(integer k=2000; k<RECORDS; k+=2000) begin
                   wait(fences>=k);
                   repeat(8) @(negedge pcie_clk);
                   host(1,5,k);
                   host(0,5,k);
               end
            end
        join
        wait(fences>=RECORDS);
        repeat(20) @(negedge pcie_clk);
        // Producer count, rejected ethernet records, enabled and BME.
        host(0,4,RECORDS);
        host(0,7,1);
        host(0,1,9);
        host(1,5,RECORDS);
        host(0,5,RECORDS);
        recover();
        if(fences!==RECORDS || beats!==32*RECORDS) $fatal(1,"wrong DMA length");
        $fclose(fd);
        $display("TRANSPORT_PASS %0d DMA records, %0d beats, one CRC drop, recovery acknowledged",fences,beats);
        $finish;
    end
endmodule
