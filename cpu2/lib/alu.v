//////////////////////////////////////////////////////////////////////////////////
// 文件名: alu.v
// 模块名: 算术逻辑单元 (Arithmetic Logic Unit)
// 功能: 执行各种算术和逻辑运算操作，包括加减法、比较、移位、逻辑运算等
//      是CPU执行阶段的核心运算部件
//////////////////////////////////////////////////////////////////////////////////

`include "defines.vh"

module alu(
    input wire [11:0] alu_control,     // ALU控制信号，12位编码确定运算类型
    input wire [31:0] alu_src1,        // ALU输入操作数1
    input wire [31:0] alu_src2,        // ALU输入操作数2
    output wire [31:0] alu_result      // ALU运算结果输出
);

    //////////////////////////////////////////////////////////////////////////////////
    // ALU运算类型控制信号解码
    //////////////////////////////////////////////////////////////////////////////////

    // 各个运算类型的使能信号
    wire op_add;     // 加法运算
    wire op_sub;     // 减法运算
    wire op_slt;     // 有符号小于比较
    wire op_sltu;    // 无符号小于比较
    wire op_and;     // 逻辑与运算
    wire op_nor;     // 逻辑或非运算
    wire op_or;      // 逻辑或运算
    wire op_xor;     // 逻辑异或运算
    wire op_sll;     // 逻辑左移
    wire op_srl;     // 逻辑右移
    wire op_sra;     // 算术右移
    wire op_lui;     // 加载上半立即数

    // 从12位控制信号中解码出各个运算类型
    // 控制信号格式: {add, sub, slt, sltu, and, nor, or, xor, sll, srl, sra, lui}
    assign {op_add, op_sub, op_slt, op_sltu,
            op_and, op_nor, op_or, op_xor,
            op_sll, op_srl, op_sra, op_lui} = alu_control;
    
    //////////////////////////////////////////////////////////////////////////////////
    // 各个运算类型的实现
    //////////////////////////////////////////////////////////////////////////////////

    // 运算结果信号定义
    wire [31:0] add_sub_result;    // 加法/减法结果
    wire [31:0] slt_result;        // 有符号比较结果
    wire [31:0] sltu_result;       // 无符号比较结果
    wire [31:0] and_result;        // 逻辑与结果
    wire [31:0] nor_result;        // 逻辑或非结果
    wire [31:0] or_result;         // 逻辑或结果
    wire [31:0] xor_result;        // 逻辑异或结果
    wire [31:0] sll_result;        // 逻辑左移结果
    wire [31:0] srl_result;        // 逻辑右移结果
    wire [31:0] sra_result;        // 算术右移结果
    wire [31:0] lui_result;        // 加载上半立即数结果

    // 逻辑运算实现
    assign and_result = alu_src1 & alu_src2;              // 按位与
    assign or_result = alu_src1 | alu_src2;               // 按位或
    assign nor_result = ~or_result;                        // 按位或非
    assign xor_result = alu_src1 ^ alu_src2;              // 按位异或
    assign lui_result = {alu_src2[15:0], 16'b0};          // 立即数加载到高16位

    // 加法器实现 (用于加法、减法和比较运算)
    // 通过控制进位输入来实现减法: A + (~B) + 1 = A - B
    wire [31:0] adder_a;           // 加法器输入A
    wire [31:0] adder_b;           // 加法器输入B
    wire        adder_cin;         // 加法器进位输入
    wire [31:0] adder_result;      // 加法器结果
    wire        adder_cout;        // 加法器进位输出

    assign adder_a = alu_src1;                                                         // 输入A始终是alu_src1
    assign adder_b = (op_sub | op_slt | op_sltu) ? ~alu_src2 : alu_src2;               // 减法时对B取反
    assign adder_cin = (op_sub | op_slt | op_sltu) ? 1'b1 : 1'b0;                      // 减法时进位输入为1
    assign {adder_cout, adder_result} = adder_a + adder_b + adder_cin;                 // 33位加法运算

    assign add_sub_result = adder_result;                                              // 加法/减法结果

    // 有符号比较 (Set Less Than)
    // 比较规则: (负数 < 正数) 或 (同号时看减法结果的符号位)
    assign slt_result[31:1] = 31'b0;                                                   // 高31位清零
    assign slt_result[0] = (alu_src1[31] & ~alu_src2[31])                              // src1负, src2正
                         | (~(alu_src1[31]^alu_src2[31]) & adder_result[31]);          // 同号, 结果为负

    // 无符号比较 (Set Less Than Unsigned)
    // 比较规则: 通过减法运算的进位输出判断 (无符号减法借位)
    assign sltu_result[31:1] = 31'b0;                                                  // 高31位清零
    assign sltu_result[0] = ~adder_cout;                                               // 进位输出取反

    // 移位运算实现
    // 移位量来自alu_src1的低5位，最多移位31位
    assign sll_result = alu_src2 << alu_src1[4:0];                   // 逻辑左移
    assign srl_result = alu_src2 >> alu_src1[4:0];                   // 逻辑右移 (高位补0)
    assign sra_result = ($signed(alu_src2)) >>> alu_src1[4:0];       // 算术右移 (高位补符号位)

    // ALU结果选择逻辑
    // 根据运算类型控制信号选择对应的运算结果输出
    // 使用按位与和或操作实现多路选择器
    assign alu_result = ({32{op_add|op_sub  }} & add_sub_result)     // 加法或减法结果
                      | ({32{op_slt         }} & slt_result)         // 有符号比较结果
                      | ({32{op_sltu        }} & sltu_result)        // 无符号比较结果
                      | ({32{op_and         }} & and_result)         // 逻辑与结果
                      | ({32{op_nor         }} & nor_result)         // 逻辑或非结果
                      | ({32{op_or          }} & or_result)          // 逻辑或结果
                      | ({32{op_xor         }} & xor_result)         // 逻辑异或结果
                      | ({32{op_sll         }} & sll_result)         // 逻辑左移结果
                      | ({32{op_srl         }} & srl_result)         // 逻辑右移结果
                      | ({32{op_sra         }} & sra_result)         // 算术右移结果
                      | ({32{op_lui         }} & lui_result);        // 加载上半立即数结果
                      
endmodule