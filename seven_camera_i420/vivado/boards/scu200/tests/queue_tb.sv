`timescale 1ns/1ps
// Fill every address of the J17 store with nonsequential 64-bit writes.
// Read the 256-bit side under backpressure, then wrap both pointers.
module queue_tb;
    reg wr_clk=0, clk=0, reset=1;
    always #4 wr_clk=~wr_clk;
    always #5 clk=~clk;
    reg wr_word=0, wr_commit=0, packet_ready=0, payload_ready=0;
    reg [6:0] wr_offset;
    reg [63:0] wr_data;
    wire wr_space, packet_valid, payload_valid, payload_last, mem_write, mem_read;
    wire [12:0] mem_waddr;
    wire [10:0] mem_raddr;
    wire [255:0] payload;
    packet_queue #(.SLOTS(64)) queue (
        .wr_clk, .wr_reset(reset), .wr_word, .wr_commit, .wr_offset, .wr_space,
        .clk, .reset, .packet_valid, .packet_ready, .payload_valid, .payload_ready,
        .payload_last, .mem_write, .mem_read, .mem_waddr, .mem_raddr
    );
    `J17_MEMORY ram (
        .clka(wr_clk), .ena(mem_write), .wea(mem_write), .addra(mem_waddr), .dina(wr_data),
        .clkb(clk), .enb(mem_read), .addrb(mem_raddr), .doutb(payload)
    );
    function automatic [63:0] key(input integer record, input integer word);
        key = {record,word};
    endfunction
    task automatic write_packet(input integer record);
        begin
            @(negedge wr_clk);
            while (!wr_space) @(negedge wr_clk);
            // Abandon the prefix as a bad Ethernet packet would do.
            wr_word=1;
            wr_offset=0;
            wr_data='1;
            @(negedge wr_clk);
            for (integer j=0;j<128;j++) begin
                wr_offset=(j*17)%128;
                wr_data=key(record,wr_offset);
                @(negedge wr_clk);
            end
            wr_word=0;
            wr_commit=1;
            @(negedge wr_clk);
            wr_commit=0;
        end
    endtask
    task automatic read_packet(input integer record);
        begin
            @(negedge clk);
            while (!packet_valid) @(negedge clk);
            packet_ready=1;
            @(negedge clk);
            packet_ready=0;
            for (integer beat=0;beat<32;beat++) begin
                repeat ((record+beat)%3+1) begin
                    #1;
                    if (!payload_valid || payload_last!==(beat==31)) $fatal(1,"read latency or TLAST");
                    for(integer lane=0;lane<4;lane++)
                        if(payload[64*lane+:64]!==key(record,beat*4+lane))
                            $fatal(1,"record %0d beat %0d lane %0d",record,beat,lane);
                    if (!payload_ready && mem_read) $fatal(1,"read during stall");
                    @(negedge clk);
                end
                payload_ready=1;
                @(negedge clk);
                payload_ready=0;
            end
        end
    endtask
    initial begin
        repeat(12) @(negedge clk);
        reset=0;
        repeat(6) @(negedge wr_clk);
        for(integer i=0;i<64;i++) write_packet(i);
        if (wr_space!==0) $fatal(1,"full queue advertised space");
        wr_word=1;
        wr_offset=0;
        wr_data='1;
        wr_commit=1;
        @(negedge wr_clk);
        if (mem_write) $fatal(1,"full queue accepted a write");
        wr_word=0;
        wr_commit=0;
        fork
            begin for(integer i=64;i<129;i++) write_packet(i); end
            begin for(integer i=0;i<129;i++) read_packet(i); end
        join
        repeat(12) @(negedge clk);
        if (packet_valid || !wr_space) $fatal(1,"bad empty state");
        $display("QUEUE_PASS 129 records, 64 slots, indexed writes, full protection, stalls and wraparound");
        $finish;
    end
    initial #300000 $fatal(1,"queue timeout");
endmodule
