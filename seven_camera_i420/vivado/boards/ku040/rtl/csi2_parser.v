// Fixed two-lane OV5647 RAW10 packet parser. PHY is the existing GDDR receiver.
// Input samples contain one byte/lane per cycle. Each HS burst starts with zeros
// and B8 sync; independent bit alignment and polarity are acquired per burst.
// Output token kinds: 0=pixel pair, 1=FS, 2=FE, 3=RAW10 line CRC result, 4=error.
module csi2_parser #(parameter WIDTH=640)(
 input clk, input reset, input active, input [15:0] raw, input [15:0] expected_width,
 output reg [31:0] token, output reg valid,
 output reg [31:0] frame_count, output reg [31:0] error_header, output reg [31:0] line_crc
);
 localparam HUNT=0, HEADER0=1, HEADER1=2, PAYLOAD=3, CRC=4, DONE=5;
 reg [2:0] state;
 reg [7:0] previous0, previous1;
 wire [15:0] window0={raw[7:0],previous0};
 wire [15:0] window1={raw[15:8],previous1};
 reg [2:0] shift0,shift1;
 reg invert0,invert1,found0,found1;
 reg [1:0] sync_wait, delay0, delay1;
 reg [2:0] active_pipe;
 reg [7:0] past0, past1, older0, older1;
 wire receiving=active || |active_pipe;
 reg hit0,hit1,pol0,pol1;
 reg [2:0] pos0,pos1;
 integer i;
 always @* begin
  hit0=0;hit1=0;pol0=0;pol1=0;pos0=0;pos1=0;
  for(i=0;i<8;i=i+1) begin
   if(!hit0 && ((window0>>i)&16'hff)==16'hb8) begin hit0=1;pos0=i;pol0=0;end
   if(!hit0 && ((window0>>i)&16'hff)==16'h47) begin hit0=1;pos0=i;pol0=1;end
   if(!hit1 && ((window1>>i)&16'hff)==16'hb8) begin hit1=1;pos1=i;pol1=0;end
   if(!hit1 && ((window1>>i)&16'hff)==16'h47) begin hit1=1;pos1=i;pol1=1;end
  end
 end
 wire [7:0] aligned0=(window0>>shift0) ^ {8{invert0}};
 wire [7:0] aligned1=(window1>>shift1) ^ {8{invert1}};
 wire [7:0] lane0=delay0==0 ? aligned0 : delay0==1 ? past0 : older0;
 wire [7:0] lane1=delay1==0 ? aligned1 : delay1==1 ? past1 : older1;
 wire [15:0] pair={lane1,lane0};
 reg [15:0] header0;
 wire [23:0] header={lane0,header0};
 function [7:0] ecc;
 input [23:0] h;
 begin
  ecc[0]=h[0]^h[1]^h[2]^h[4]^h[5]^h[7]^h[10]^h[11]^h[13]^h[16]^h[20]^h[21]^h[22]^h[23];
  ecc[1]=h[0]^h[1]^h[3]^h[4]^h[6]^h[8]^h[10]^h[12]^h[14]^h[17]^h[20]^h[21]^h[22]^h[23];
  ecc[2]=h[0]^h[2]^h[3]^h[5]^h[6]^h[9]^h[11]^h[12]^h[15]^h[18]^h[20]^h[21]^h[22];
  ecc[3]=h[1]^h[2]^h[3]^h[7]^h[8]^h[9]^h[13]^h[14]^h[15]^h[19]^h[20]^h[21]^h[23];
  ecc[4]=h[4]^h[5]^h[6]^h[7]^h[8]^h[9]^h[16]^h[17]^h[18]^h[19]^h[20]^h[22]^h[23];
  ecc[5]=h[10]^h[11]^h[12]^h[13]^h[14]^h[15]^h[16]^h[17]^h[18]^h[19]^h[21]^h[22]^h[23];
  ecc[7:6]=0;
 end
 endfunction
 function [15:0] crc_byte;
 input [15:0] old_crc;
 input [7:0] data;
 reg [15:0] c;
 integer bit_index;
 begin
  c=old_crc^{8'b0,data};
  for(bit_index=0;bit_index<8;bit_index=bit_index+1)
   c=(c>>1)^(c[0]?16'h8408:16'h0000);
  crc_byte=c;
 end
 endfunction
 reg [15:0] checksum;
 reg [11:0] remaining;
 reg pixels;
 reg [2:0] unpack_phase;
 reg [7:0] held_pixel;
 wire [15:0] word_count={lane0,header0[15:8]};
 always @(posedge clk) begin
  valid<=0;
  previous0<=raw[7:0];previous1<=raw[15:8];
  active_pipe<={active_pipe[1:0],active};
  {older0,past0}<={past0,aligned0};
  {older1,past1}<={past1,aligned1};
  if(reset) begin
   state<=HUNT;found0<=0;found1<=0;frame_count<=0;
   previous0<=0;previous1<=0;token<=0;error_header<=0;line_crc<=0;active_pipe<=0;
   sync_wait<=0;delay0<=0;delay1<=0;
  end else if(!receiving) begin
   if(state==PAYLOAD || state==CRC || state==HEADER1) begin token<=32'h00040002;valid<=1;end
   state<=HUNT;found0<=0;found1<=0;sync_wait<=0;
  end else begin
   case(state)
    HUNT: begin
     if(!found0 && hit0) begin found0<=1;shift0<=pos0;invert0<=pol0;end
     if(!found1 && hit1) begin found1<=1;shift1<=pos1;invert1<=pol1;end
     if ((found0 || hit0) && (found1 || hit1)) begin
      // Delay whichever lane saw SoT first. Keep ECC and CRC checks on the
      // reassembled packet so a false sync cannot publish an RGB frame.
      delay0<=found0 ? sync_wait : 0;
      delay1<=found1 ? sync_wait : 0;
      state<=HEADER0;
     end else if(found0 || found1 || hit0 || hit1) begin
      if(sync_wait==2) begin token<=32'h00040003;valid<=1;state<=DONE;end
      else sync_wait<=sync_wait+1'b1;
     end
    end
    HEADER0: begin header0<=pair;state<=HEADER1;end
    HEADER1: begin
     if(lane1!=ecc(header) || header0[7:6]!=0) begin error_header<={lane1,header};token<=32'h00040004;valid<=1;state<=DONE;end
     else if(header0[7:0]==0) begin token<={14'b0,2'd1,word_count};valid<=1;frame_count<=frame_count+1;state<=DONE;end
     else if(header0[7:0]==1) begin token<={14'b0,2'd2,word_count};valid<=1;state<=DONE;end
     // OV5647 LINE_SYNC_ENABLE emits ECC-validated LS/LE short packets.
     // DDR row ownership remains proved by exact payload bytecount and CRC.
     else if(header0[7:0]==2 || header0[7:0]==3) state<=DONE;
     else if((header0[7:0]==8'h2b && word_count==((expected_width*5)>>2)) ||
             (header0[7:0]==8'h12 && word_count!=0 && word_count<=4096 && !word_count[0])) begin
      remaining<=word_count>>1;checksum<=16'hffff;pixels<=header0[7:0]==8'h2b;unpack_phase<=0;state<=PAYLOAD;
     end else begin error_header<={lane1,header};token<=32'h00040005;valid<=1;state<=DONE;end
    end
    PAYLOAD: begin
     checksum<=crc_byte(crc_byte(checksum,lane0),lane1);
     // RAW10 group: P0[9:2],P1[9:2],P2[9:2],P3[9:2],packedLSBs.
     // Check CRC on every transmitted byte before discarding the low pixel bits.
     if(pixels) begin
      case(unpack_phase)
       0,1: begin token<={16'b0,pair};valid<=1;end
       2: begin held_pixel<=lane1;end
       3: begin token<={16'b0,lane0,held_pixel};valid<=1;held_pixel<=lane1;end
       4: begin token<={16'b0,lane0,held_pixel};valid<=1;end
      endcase
      unpack_phase <= unpack_phase==4 ? 0 : unpack_phase+1;
     end
     remaining<=remaining-1;
     if(remaining==1) state<=CRC;
    end
    CRC: begin
     if(pixels) begin
      line_crc<={pair,checksum};
      token<=32'h00030000 | (pair!=checksum);valid<=1;
     end
     else if(pair!=checksum) begin token<=32'h00040006;valid<=1;end
     state<=DONE;
    end
    DONE: begin end
    default: state<=HUNT;
   endcase
  end
 end
endmodule
