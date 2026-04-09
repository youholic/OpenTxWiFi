module	ifft_bitreverse(
    input  i_clk, 
    input  i_reset, 
    input  i_ce, 
    input  [31:0] i_data, 
    output [31:0] o_data, 
    output o_sync
    );

reg	[31:0]	brmem [0:((1<<7)-1)];


endmodule
