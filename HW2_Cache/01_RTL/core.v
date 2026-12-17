// Multi-cycle HW2 core. Requests stay asserted until ready.

module core (
    input clk,
    input rst_n,
    output req_I,
    input ready_I,
    output read_D,
    input ready_D,

    // for mem_D
    output reg mem_wen_D,          // high: writes data to D-mem, low: reads data from D-mem
    output reg [31:0] mem_addr_D,  // the specific address to fetch/store data
    output reg [31:0] mem_wdata_D, // data writing to D-mem
    input  [31:0] mem_rdata_D, // data reading from D-mem

    // for mem_I
    output [31:0] mem_addr_I,  // the fetching address of next instruction
    input  [31:0] mem_rdata_I  // instruction reading from I-mem
);

/*------Parameters------*/
//FSM state
localparam IDLE = 3'd0;
localparam IF = 3'd1;
localparam DEC = 3'd2;
localparam EXE = 3'd3;
localparam WB = 3'd4;
localparam NEXT_PC = 3'd5;
localparam PROC_END = 3'd6;
//opcode def
localparam OP_R_TYPE = 7'b0110011;
localparam OP_I_ALU = 7'b0010011;
localparam OP_LOAD = 7'b0000011;
localparam OP_STORE = 7'b0100011;
localparam OP_BRANCH = 7'b1100011;
localparam OP_JAL = 7'b1101111;
localparam OP_JALR = 7'b1100111;

/*------Wires and Registers------*/
reg [31:0] pc, next_pc;
reg [2:0] state, next_state;
reg [31:0] instr;
reg [31:0] r1_data, r2_data;
reg [31:0] alu_result;
reg [31:0] mem_rdata_latch;
reg reg_we;
reg [31:0] reg_wdata;
reg [4:0] reg_waddr;
reg [31:0] regfile [0:31];
wire [6:0] opcode = instr[6:0];
wire [4:0] r1 = instr[19:15];
wire [4:0] r2 = instr[24:20];
wire [4:0] rd = instr[11:7];
wire [2:0] funct3 = instr [14:12];
wire [6:0] funct7 = instr [31:25];
wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

integer i;
assign mem_addr_I = pc;
assign req_I = (state == IF);
assign read_D = (state == WB) && (opcode == OP_LOAD);
wire waiting = (req_I && !ready_I) || ((read_D || mem_wen_D) && !ready_D);
/*------Combanational Block------*/
//Next state logic
always @(*) begin
    next_state = state;
    case(state)
        IDLE: begin
            next_state = IF;
        end
        IF: begin
            next_state = DEC;
        end
        DEC: begin
            next_state = EXE;
        end
        EXE: begin
            next_state = WB;
        end
        WB: begin
            if(instr == 32'h00000033 && r1 == 5'd0 && r2 == 5'd0 && rd == 5'd0 && pc != 32'b0) next_state = PROC_END;
            else next_state = IF;
        end
        PROC_END: begin
            next_state = PROC_END;
        end
        default: next_state = IDLE;
    endcase
end

/*------Sequential Block------*/

//FSM state reg
always @(posedge clk) begin
    if(!rst_n) begin
        state <= IDLE;
    end
    else if (!waiting) begin
        state <= next_state;
    end
end

always @(posedge clk) begin
    if(!rst_n) begin
        pc <= 32'b0;
        instr <= 32'b0;
        next_pc <= 32'b0;
        r1_data <=32'b0;
        r2_data <=32'b0;
        alu_result <=32'b0;
        mem_rdata_latch <= 32'b0;
        reg_we <= 1'b0;
        reg_wdata <= 32'b0;
        mem_wen_D <= 1'b0;
        mem_addr_D <= 32'b0;
        mem_wdata_D <= 32'b0;
        for (i = 0; i < 32; i = i + 1) regfile[i] <= 32'b0;
    end
    else if (!waiting) begin
        case(state)
        IDLE: begin
            pc <= 32'b0;
            reg_we <= 1'b0;
            mem_wen_D <= 1'b0;
            mem_addr_D <= 32'b0;
            mem_wdata_D <= 32'b0;
            //some memory wires need to be initialized
        end
        IF: begin
            // I-cache already converted the HW2 byte order.
            instr <= mem_rdata_I;
            next_pc <= pc + 32'd4;
            mem_wen_D <= 1'b0;
        end
        DEC: begin
            //add(I), sub(R), and(R), or(R), slt(R)
            //lw(I), sw(S)
            //beq(B)
            //jal(I), jalr(I)
            r1_data <= regfile[r1];
            r2_data <= regfile[r2];
            reg_we <= 1'b0;
            reg_waddr <= rd;
        end
        EXE: begin
            // prepare memory interface one cycle early (so memory sees stable signals at its posedge)
            // default: no write
            mem_wen_D <= 1'b0;
            case(opcode)
                OP_R_TYPE: begin
                    case(funct3)
                        3'b000: alu_result <= (funct7[5]) ? ($signed(r1_data)-$signed(r2_data)): //sub
                                                            ($signed(r1_data)+$signed(r2_data)); //add
                        3'b111: alu_result <= r1_data & r2_data; //and
                        3'b110: alu_result <= r1_data | r2_data; //or
                        3'b010: alu_result <= ($signed(r1_data) < $signed(r2_data)) ? 32'd1 : 32'd0; // slt
                        default : alu_result <= 32'd0;
                    endcase
                end
                OP_LOAD: begin
                    alu_result <= r1_data + imm_i;
                    // set address for load one cycle earlier
                    mem_addr_D <= r1_data + imm_i;
                    mem_wen_D <= 1'b0;
                end
                OP_STORE: begin
                    alu_result <= r1_data + imm_s;
                    // prepare write data/address/enable one cycle earlier
                    mem_addr_D <= r1_data + imm_s;
                    mem_wdata_D <= {r2_data[7:0], r2_data[15:8], r2_data[23:16], r2_data[31:24]};
                    mem_wen_D <= 1'b1;
                end
                OP_BRANCH: begin
                    if(r1_data == r2_data) next_pc <= pc + imm_b;
                end
                OP_JAL: begin
                    alu_result <= pc + 32'd4;
                    next_pc <= pc + imm_j;
                end
                OP_JALR: begin
                    alu_result <= pc + 32'd4;
                    next_pc <= (r1_data + imm_i) & ~32'b1;
                end
            endcase
        end
        WB: begin
            mem_wen_D <= 1'b0;
            case (opcode)
                OP_R_TYPE: begin
                    reg_we <= 1'b1;
                    reg_waddr <= rd;
                    reg_wdata <= alu_result;
                    if(rd != 5'd0) regfile[rd] <= alu_result;
                end
                OP_LOAD: begin
                    mem_rdata_latch <= mem_rdata_D;
                    reg_we <= 1'b1;
                    reg_waddr <= rd;
                    reg_wdata <= {mem_rdata_D[7:0], mem_rdata_D[15:8], mem_rdata_D[23:16], mem_rdata_D[31:24]};
                    if(rd != 5'd0) regfile[rd] <= {mem_rdata_D[7:0], mem_rdata_D[15:8], mem_rdata_D[23:16], mem_rdata_D[31:24]};
                end
                OP_JAL, OP_JALR: begin
                    reg_we <= 1'b1;
                    reg_waddr <= rd;
                    reg_wdata <= alu_result;
                    if(rd != 5'd0) regfile[rd] <= alu_result;
                end
                default:  reg_we <= 1'b0;
            endcase
            pc <= next_pc;
            //reg_we <= 1'b0;
        end
        PROC_END: begin
            reg_we <= 1'b0;
            mem_wen_D <= 1'b0;
        end
        endcase
    end
end
endmodule
