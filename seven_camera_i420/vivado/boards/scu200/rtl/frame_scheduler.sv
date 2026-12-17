// Experimental descriptor scheduler. Source-side buffering owns the pixel data.
module frame_scheduler #(
 parameter integer DESC_WIDTH = 128
) (
 input wire clk, reset,
 input wire [2:0] in_valid,
 output wire [2:0] in_ready,
 input wire [3*DESC_WIDTH-1:0] in_desc,
 output reg out_valid,
 input wire out_ready,
 output reg [1:0] out_camera,
 output reg [DESC_WIDTH-1:0] out_desc
);
 reg [2:0] pending;
 reg [DESC_WIDTH-1:0] descriptor [0:2];
 reg [1:0] next_camera;
 integer offset, candidate, selected, i;
 always @* begin
  selected=-1;
  for (offset=0;offset<3;offset=offset+1) begin
   candidate=next_camera+offset;
   if (candidate>=3) candidate=candidate-3;
   if (selected==-1 && pending[candidate]) selected=candidate;
  end
 end
 assign in_ready=~pending;
 always @(posedge clk) begin
  if (reset) begin
   pending<=0;out_valid<=0;out_camera<=0;out_desc<=0;next_camera<=0;
  end else begin
   for (i=0;i<3;i=i+1) if (in_valid[i] && in_ready[i]) begin
    descriptor[i]<=in_desc[i*DESC_WIDTH +: DESC_WIDTH];
    pending[i]<=1;
   end
   if (!out_valid || out_ready) begin
    if (selected>=0) begin
     out_valid<=1;out_camera<=selected;out_desc<=descriptor[selected];
     pending[selected]<=0;
     next_camera <= (selected==2) ? 0 : selected+1;
    end else out_valid<=0;
   end
  end
 end
endmodule
