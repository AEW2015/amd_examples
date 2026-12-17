// Four distinct, address-dependent synchronous memory models and a stalled sink.
module mosaic_tb;
    reg clk=0, reset=1, available_d=0;
    always #4 clk = ~clk;
    wire snapshot, leased, valid, ready, last;
    wire [7:0] data;
    wire [15:0] y;
    wire [14:0] uv;
    wire [3:0] read;
    reg [31:0] pixels[0:3];
    wire out_valid, out_last;
    wire [7:0] out_data;
    integer cycle=0, frames=0, packets=0, position=0, start_cycle, fd;
    wire out_ready = cycle % 11 != 2 && cycle % 17 != 5;
    mosaic_i420 dut (
        .clk, .reset, .snapshot, .leased, .valid, .ready, .data, .last,
        .available_A(1'b1), .available_B(1'b1), .available_C(1'b1), .available_D(available_d),
        .read_A(read[0]), .read_B(read[1]), .read_C(read[2]), .read_D(read[3]),
        .pixels_A(pixels[0]), .pixels_B(pixels[1]), .pixels_C(pixels[2]), .pixels_D(pixels[3]),
        .read_index(y), .chroma_read_index(uv)
    );
    pcr1_records tx (.clk, .reset, .in_valid(valid), .in_ready(ready), .in_data(data), .in_last(last),
                     .out_valid, .out_ready, .out_data, .out_last);
    initial begin
        fd=$fopen("records.bin","wb");
        if (!fd) $fatal(1,"Cannot create test file");
        repeat (4) @(negedge clk);
        reset=0;
        repeat (8) @(negedge clk);
        available_d=1;
    end
    genvar k;
    generate for (k=0; k<4; k=k+1) begin
        always @(posedge clk) if (read[k]) begin
            if (y>=38400 || uv>=19200 || !leased) $fatal(1,"Bad BRAM request");
            pixels[k] <= {8'(uv + k*11 + 159),8'(y*2 + k*23 + 1),8'(uv + k*11 + 73),8'(y*2 + k*23)};
        end
    end endgenerate
    reg stalled=0;
    reg [8:0] prev;
    always @(posedge clk) begin
        cycle=cycle+1;
        if (cycle > 4300000) $fatal(1,"Timeout");
        if (snapshot) begin
            if (!available_d) $fatal(1,"Early frame");
            if (frames==1) begin
                if (cycle-start_cycle!=4166667 || packets!=3109) $fatal(1,"Incorrect cadence or packet count");
                $display("PASS frame_period=%0d packets=%0d",cycle-start_cycle,packets);
                $fclose(fd);
                $finish;
            end
            start_cycle=cycle;
            frames=frames+1;
        end
        if (stalled && (!out_valid || {out_last,out_data}!==prev)) $fatal(1,"Unstable stalled data");
        stalled=out_valid && !out_ready;
        prev={out_last,out_data};
        if (out_valid && out_ready) begin
            if ((^out_data)===1'bx || out_last!==(position==1023)) $fatal(1,"Bad packet");
            $fwrite(fd,"%c",out_data);
            if (out_last) begin
                packets=packets+1;
                position=0;
            end else position=position+1;
        end
    end
endmodule
