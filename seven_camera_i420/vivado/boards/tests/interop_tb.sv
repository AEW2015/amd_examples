`timescale 1ns/1ps
// The record FIFO is represented by six complete KU040 test packets.
module interop_tb;
    reg clk=0, reset=1;
    always #4 clk=~clk;
    reg [7:0] source[0:6143];
    wire ready, txc, ctl;
    wire [3:0] txd;
    integer payload=0, fd;
    ethernet_record_tx tx (
        .clk, .reset, .packet_valid(payload<6144), .payload_ready(ready),
        .payload(source[payload]), .packet_last(payload%1024==1023),
        .eth_txd(txd), .eth_txc(txc), .eth_ctl(ctl), .eth_reset_n(), .sfp_tx_disable()
    );
    always @(posedge clk) if (ready) payload<=payload+1;

    // Functional PHY bridge. Reassemble low and high RGMII nibbles on the
    // forwarded clock, then present one GMII byte per cycle to J17.
    reg [3:0] lo;
    reg [7:0] rx_data=0;
    reg rx_dv=0, rx_er=0;
    integer frame=0, pos=0, words=0;
    always @(posedge txc) begin
        #1;
        lo=txd;
        rx_dv=ctl;
        @(negedge txc);
        #1;
        rx_er=rx_dv^ctl;
        rx_data={txd,lo};
        if (rx_dv && !reset) begin
            $fwrite(fd,"%c",rx_data);
            // Corrupt just one FCS bit after observing the original wire data.
            if (frame==2 && pos==1049) rx_data=rx_data^8'h01;
        end
    end

    wire word_valid, commit;
    wire [6:0] offset;
    wire [63:0] word_data;
    wire [31:0] dropped;
    ethernet_record_rx #(.RX_WIDTH(8)) rx (
        .rx_clk(clk), .reset, .rx_data, .rx_dv, .rx_er, .space(1'b1),
        .word_valid, .commit, .offset, .word_data, .dropped
    );
    always @(posedge clk) if (!reset) begin
        if (rx_er) $fatal(1,"TX_CTL changed mid-byte");
        if (word_valid) begin
            if (offset!==words || words>=128) $fatal(1,"bad offset");
            for (integer i=0;i<8;i++)
                if (word_data[8*i+:8]!==source[frame*1024+words*8+i])
                    $fatal(1,"frame %0d word %0d byte %0d differs",frame,words,i);
            words=words+1;
        end
        if (rx_dv) pos=pos+1;
        else if (pos!=0) begin
            if (pos!=1050 || words!=128 || commit!==(frame!=2))
                $fatal(1,"frame %0d bytes=%0d words=%0d commit=%b",frame,pos,words,commit);
            frame=frame+1;
            pos=0;
            words=0;
        end else if (commit) $fatal(1,"extra commit");
    end
    initial begin
        fd=$fopen("selected.bin","rb");
        if (!fd || $fread(source,fd)!=6144) $fatal(1,"cannot read selected records");
        $fclose(fd);
        fd=$fopen("rgmii.bin","wb");
        if (!fd) $fatal(1,"cannot open RGMII trace");
        repeat(5) @(negedge clk);
        reset=0;
        wait(frame==6);
        repeat(8) @(negedge clk);
        if (dropped!==1 || payload!=6144) $fatal(1,"dropped=%0d payload=%0d",dropped,payload);
        $fclose(fd);
        $finish;
    end
    initial #56000 $fatal(1,"link timeout");
endmodule
