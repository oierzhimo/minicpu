module fwd_mux (
    input  wire [31:0] orig,        // ID/EX 送来的原寄存器值
    input  wire [31:0] ex_mem_val,  // EX/MEM 的 alu_result
    input  wire [31:0] mem_wb_val,  // MEM/WB 的 wb_data
    input  wire [1:0]  sel,         // fwdA 或 fwdB
    output reg  [31:0] op           // 送 ALU 的操作数
);
    always @(*) begin
        case (sel)
            2'b00: op = orig;
            2'b01: op = ex_mem_val;
            2'b10: op = mem_wb_val;
            default: op = orig;
        endcase
    end
endmodule
