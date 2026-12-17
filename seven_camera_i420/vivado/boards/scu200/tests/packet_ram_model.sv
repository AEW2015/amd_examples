`timescale 1ns/1ps
// Test fixture only. Supply the Vivado BMG simulation wrapper with --bmg-dir
// to replace this functional model with the generated IP.
`ifndef J17_MEMORY
`define J17_MEMORY packet_ram_model
module packet_ram_model (
    input wire clka, ena, input wire [0:0] wea, input wire [12:0] addra,
    input wire [63:0] dina, input wire clkb, enb, input wire [10:0] addrb,
    output reg [255:0] doutb
);
    reg [63:0] memory[0:8191];
    always @(posedge clka) if (ena && wea[0]) memory[addra]<=dina;
    always @(posedge clkb) if (enb)
        for(integer lane=0;lane<4;lane++)
            doutb[lane*64+:64]<=memory[{addrb,lane[1:0]}];
endmodule
`endif
