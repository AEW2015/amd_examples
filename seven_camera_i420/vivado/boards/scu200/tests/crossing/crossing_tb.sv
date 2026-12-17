`timescale 1ns/1ps
module crossing_tb;
    logic source_clk=0, store_clk=0, store_reset=1;
    logic run_store=1, passed=0;
    always #5 source_clk = !source_clk;
    always #4 if (run_store) store_clk = !store_clk;

    logic in_valid=0, in_sof=0, in_eol=0, in_fault=0;
    logic [31:0] in_data=0;
    wire [63:0] in_frame_id = 64'hface_0123_4567_0000 + in_data;
    wire [63:0] in_ticks = 64'hcafe_7654_3210_0000 + in_data;
    wire in_metadata_valid = in_sof;
    wire out_valid, out_sof, out_eol, out_fault, out_metadata_valid, overflow_seen;
    wire [31:0] out_data;
    wire [63:0] out_frame_id, out_ticks;
    crossing_dut dut (.*);

    // Inspect the actual generated module boundary, including the cycles
    // when the camera has already advanced but the FIFO cannot accept data.
    bit stalled=0;
    logic [167:0] held_data;
    int stalled_cycles=0;
    always @(posedge source_clk) begin
        if (!dut.J31_word_cdc.fifo_aresetn) begin
            stalled=0;
        end else begin
            if (stalled && (dut.J31_word_cdc.tx_valid !== 1'b1
                            || dut.J31_word_cdc.tx_data !== held_data))
                $fatal(1,"AXI transfer changed under backpressure");
            stalled = dut.J31_word_cdc.tx_valid && !dut.J31_word_cdc.tx_ready;
            if (stalled) stalled_cycles++;
            held_data = dut.J31_word_cdc.tx_data;
        end
    end

    task automatic drive(input int id, input bit sof=0, eol=0, fault=0);
        @(negedge source_clk);
        in_valid = id != 0;
        in_data = id;
        in_sof = sof;
        in_eol = eol;
        in_fault = fault;
    endtask

    int first=1, last=3, received=0, faults=0, prefix_count;
    bit aborted=0;
    always @(posedge store_clk) begin
        if (store_reset && out_valid) $fatal(1,"Data valid during reset");
        if (out_valid) begin
            if (out_fault) begin
                if ({out_sof,out_eol,out_metadata_valid,out_data,out_frame_id,out_ticks} !== '0)
                    $fatal(1,"Abort marker contains camera data");
                if (aborted) $fatal(1,"Duplicate abort marker");
                aborted=1;
                faults++;
            end else begin
                if (aborted || out_data !== first+received || out_sof !== (out_data==first)
                    || out_eol !== (out_data==last)) $fatal(1,"Unexpected beat %0d",out_data);
                if (out_frame_id !== 64'hface_0123_4567_0000 + out_data
                    || out_ticks !== 64'hcafe_7654_3210_0000 + out_data
                    || out_metadata_valid !== out_sof) $fatal(1,"Metadata mismatch");
                received++;
            end
        end
    end

    initial begin
        repeat (25) @(negedge store_clk);
        store_reset=0;
        repeat (64) @(negedge source_clk);
        // Drop pre-frame data and collapse a held input fault into one marker.
        drive(99);
        drive(1,1);
        drive(2);
        drive(3,0,1);
        drive(0,0,0,1);
        drive(4,0,0,1);
        drive(5);
        drive(0);
        repeat (32) @(negedge store_clk);
        if (received!=3 || faults!=1 || overflow_seen) $fatal(1,"Sensor fault sequence failed");

        // Stop the read clock long enough to overflow the nonstallable input.
        // The write-side beat must remain stable until accepted, followed by
        // exactly one empty abort marker and no suffix of the damaged frame.
        run_store=0;
        first=100; last=349; received=0; aborted=0;
        for (int n=100; n<350; n++) drive(n,n==100,n==349);
        drive(0);
        run_store=1;
        repeat (180) @(negedge store_clk);
        if (!stalled_cycles || received<4 || received>=250 || faults!=2 || !aborted || !overflow_seen)
            $fatal(1,"Overflow recovery failed after %0d words",received);
        prefix_count=received;

        first=400; last=401; received=0; aborted=0;
        drive(399);
        drive(400,1);
        drive(401,0,1);
        drive(0);
        repeat (32) @(negedge store_clk);
        if (received!=2 || faults!=2) $fatal(1,"No clean recovery at next SOF");

        // Flush outstanding words. No older frame may escape after release.
        run_store=0;
        drive(502,1);
        drive(503);
        drive(0);
        store_reset=1;
        run_store=1;
        repeat (40) @(negedge store_clk);
        store_reset=0;
        repeat (64) @(negedge source_clk);
        if (overflow_seen) $fatal(1,"Overflow stayed set after reset");
        first=600; last=1599; received=0;
        drive(599);
        for (int n=600; n<=1599; n++) drive(n,n==600,n==1599);
        drive(0);
        repeat (64) @(negedge store_clk);
        if (received!=1000 || faults!=2 || overflow_seen) $fatal(1,"Steady-state transfer failed");
        $display("CROSSING_PASS prefix=%0d faults=%0d continuous=%0d stalls=%0d",
                 prefix_count,faults,received,stalled_cycles);
        passed=1;
        #10;
        $finish;
    end
    initial #100000 $fatal(1,"Crossing simulation timed out");
endmodule
