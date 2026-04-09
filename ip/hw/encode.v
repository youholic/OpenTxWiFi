module encode (
    input  wire clk,
    input  wire arst,
    input  wire enc_en,
    input  wire enc_in,

    output wire [1:0] enc_out
);
    reg [5:0] state;
    always @(posedge clk)
    if (arst) begin
        state <= 0;
    end else if(enc_en) begin
        state <= {state[4:0], enc_in};
    end
    assign enc_out[0] =  enc_in ^ state[0] ^ state[1] ^ state[2] ^ state[5];
    assign enc_out[1] =  enc_in ^ state[1] ^ state[2] ^ state[4] ^ state[5];

endmodule