// Exercise a complete 1296x972 sensor raster, a rejected frame and recovery.
module tile_tb;
    reg clk=0, reset=1, valid=0, verdict=0, good=0, recovery=0, snapshot=0, leased=0;
    always #4 clk=~clk;
    integer x=0,y=0,count_y=0,count_uv=0;
    wire active, ready, published, available, writing_y, writing_uv, color_ready;
    wire [16:0] address_y, read_y;
    wire [15:0] address_uv, read_uv, y_pair, uv_pair;
    wire [31:0] pixels;
    wire [71:0] video = {36'd0,8'(y),4'd0,8'(x+1),4'd0,8'(x),4'd0};
    pcam_quad_tile dut (
        .clk,.reset,.yuv(video),.color_valid(valid),.color_ready,.sof(x==0 && y==0),.eol(x==647),
        .write_address(address_y),.chroma_write_address(address_uv),.read_address(read_y),.chroma_read_address(read_uv),
        .y_data(y_pair),.uv_data(uv_pair),.store_pair(writing_y),.store_chroma(writing_uv),
        .y_pair(16'd0),.chroma_pair(16'd0),.verdict_valid(verdict),.verdict_good(good),
        .frame_open(active),.verdict_ready(ready),.available,.snapshot,.leased,.published,
        .read_index(16'd0),.chroma_read_index(15'd0),.pixels,.recover(recovery)
    );
    always @(posedge clk) begin
        if(writing_y) begin
            if(address_y!==count_y || y_pair!=={8'(x),8'(x-2)}) $fatal(1,"Wrong Y data or address");
            count_y=count_y+1;
        end
        if(writing_uv) begin
            if(address_uv!==count_uv || uv_pair!=={8'(y),8'(x-1)}) $fatal(1,"Wrong chroma data or address");
            count_uv=count_uv+1;
        end
    end
    initial begin
        repeat (4) @(negedge clk);
        reset=0;
        valid=1;
        for(y=0; y<972; y=y+1)
            for(x=0; x<648; x=x+1) @(negedge clk);
        valid=0;
        verdict=1;
        good=1;
        #1;
        if(!published || !ready || available || count_y!=38400 || count_uv!=19200) $fatal(1,"Publication");
        @(negedge clk);
        snapshot=1;
        verdict=0;
        @(negedge clk);
        snapshot=0;
        leased=1;
        good=0;
        verdict=1;
        #1;
        if (!ready || published || !available || !active) $fatal(1,"Rejected frame changed public slot");
        @(negedge clk);
        recovery=1;
        verdict=0;
        @(negedge clk);
        if (!available || active || read_y!==0 || read_uv!==0) $fatal(1,"Recovery lost active slot");
        recovery=0;
        #1;
        if (!active || address_y!==38400 || address_uv!==19200) $fatal(1,"No second slot");
        $display("PASS full 1296x972 raster, 38,400 luma and 19,200 UV writes, reject, restart and lease");
        $finish;
    end
endmodule
