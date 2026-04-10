module scram_serial (
    input  wire clk,
    input  wire arst,
    input  wire enable,
    input  wire scram_in,
    input  wire [6:0] init_scram_state,

    output wire scram_out
);

    reg [6:0] scram_state;
    assign scram_out = scram_state[3] ^ scram_state[6] ^ scram_in;

    always @(posedge clk) begin
        if(arst)begin
            scram_state <= init_scram_state; 
        end
        else begin
            if(enable)begin
                scram_state <= {scram_state[5:0], (scram_state[3] ^ scram_state[6])};
            end
        end
    end
endmodule