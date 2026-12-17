// Model the two RGMII output edges. The AXI source behaves like an already
// filled packet FIFO. Test two records, including the idle interval between them.
module ODDRE1(input wire C,D1,D2,SR,output reg Q);
    reg second;
    always @(posedge C) begin Q <= D1; second <= D2; end
    always @(negedge C) Q <= second;
endmodule

module ethernet_tb;
    reg clk=0, reset=1;
    always #4 clk=~clk;
    integer n=0, fd, cycles=0, idle=0, sent=0;
    wire ready, ctl, txc, enabled, disabled;
    wire [3:0] txd;
    ethernet_record_tx dut(.clk, .reset, .packet_valid(n<2048), .payload_ready(ready),
                           .payload(n[7:0]), .packet_last(n%1024==1023), .eth_txd(txd),
                           .eth_txc(txc), .eth_ctl(ctl), .eth_reset_n(enabled), .sfp_tx_disable(disabled));
    always @(posedge clk) begin
        if (ready) n <= n+1;
        cycles=cycles+1;
        if (cycles>2200) $fatal(1,"Timeout");
    end
    reg [3:0] low;
    initial begin
        fd=$fopen("ethernet.bin","wb");
        if(!fd) $fatal(1,"Cannot open Ethernet capture");
        repeat(4) @(negedge clk);
        reset=0;
        while(sent<2100) begin
            @(posedge txc);
            #1;
            if (!enabled || !disabled) $fatal(1,"Unexpected board enables");
            if (ctl) begin
                if (sent==1050 && idle<12) $fatal(1,"Frame gap too short");
                low=txd;
                @(negedge txc);
                #1;
                if (!ctl) $fatal(1,"TX control changed within a byte");
                $fwrite(fd,"%c",{txd,low});
                sent=sent+1;
                idle=0;
            end else idle=idle+1;
        end
        if(n!=2048) $fatal(1,"Lost payload byte");
        $fclose(fd);
        $finish;
    end
endmodule
