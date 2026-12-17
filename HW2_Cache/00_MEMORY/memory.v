module memory # (
    parameter DATA_WIDTH = 32,
    parameter DATA_DEPTH = 32,
    parameter ADDR_WIDTH = 5 // 2^ADDR_WIDTH >= DATA_DEPTH
) (
    input clk,
    input wen, // 0: read / 1: write
    input [ADDR_WIDTH-1:0] a,
    input [DATA_WIDTH-1:0] d,
    output [DATA_WIDTH-1:0] q
);

    integer i;

    reg [DATA_WIDTH-1:0] mem[0:DATA_DEPTH-1];
    reg [DATA_WIDTH-1:0] mem_next[0:DATA_DEPTH-1];

    assign q = mem[a];

    always @(*) begin
        for (i=0; i<DATA_DEPTH; i=i+1) begin
            mem_next[i] = (wen && (a == i)) ? d : mem[i];
        end
    end

    always @(posedge clk) begin
        for (i=0; i<DATA_DEPTH; i=i+1) begin
            mem[i] <= mem_next[i];
        end
    end

endmodule