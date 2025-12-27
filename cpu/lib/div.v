`include "defines.vh"
//////////////////////////////////////////////////////////////////////////////////
// 文件名: div.v
// 模块名: 32位除法器 (32-bit Divider)
// 功能: 实现32位有符号和无符号整数除法运算
//      使用非恢复余数算法（试商法），需要32个时钟周期完成
//
// 工作原理：
// 1. 将被除数和除数转换为正数进行运算
// 2. 使用移位和减法进行32轮试商
// 3. 根据原始符号调整结果符号
// 4. 输出64位结果：高32位为余数，低32位为商
//
// 状态机：
// - DivFree: 空闲状态，等待开始信号
// - DivByZero: 除零错误状态
// - DivOn: 运算进行中，进行试商
// - DivEnd: 运算结束，输出结果
//
// 在CPU中的应用：
// - 执行MIPS的DIV/DIVU指令
// - 结果存储到HI(余数)和LO(商)寄存器中
//////////////////////////////////////////////////////////////////////////////////

`include "defines.vh"

module div(
	input wire rst,							// 复位信号，低电平有效
	input wire clk,							// 时钟信号
	input wire signed_div_i,				// 是否为有符号除法运算 (1=有符号, 0=无符号)
	input wire[31:0] opdata1_i,				// 被除数 (dividend)
	input wire[31:0] opdata2_i,				// 除数 (divisor)
	input wire start_i,						// 开始除法运算信号
	input wire annul_i,						// 取消除法运算信号
	output reg[63:0] result_o,				// 除法运算结果 [63:32]=余数, [31:0]=商
	output reg ready_o						// 运算完成标志 (1=完成, 0=进行中)
);
	////////////////////////////////////////////////////////////////////////////////
	// 内部信号定义
	////////////////////////////////////////////////////////////////////////////////

	wire [32:0] div_temp;                   // 减法结果：被减数(dividend[63:32]) - 除数(divisor)
	reg [5:0] cnt;                          // 试商轮数计数器 (0-31，共32轮)
	reg[64:0] dividend;                     // 工作寄存器：
	                                        // [64:33]: 当前被减数 (每次迭代的中间结果)
	                                        // [32:1]: 被除数剩余部分 (未参与运算的位)
	                                        // [0]: 当前商位
	reg [1:0] state;                        // 状态机状态
	reg[31:0] divisor;                      // 除数寄存器 (正数形式)
	reg[31:0] temp_op1;                     // 被除数临时寄存器 (正数形式)
	reg[31:0] temp_op2;                     // 除数临时寄存器 (正数形式)

	// 试商判断：当前被减数 - 除数
	// 如果结果最高位为0，表示够减，商位为1；否则商位为0
	assign div_temp = {1'b0, dividend[63: 32]} - {1'b0, divisor};
	
	
	always @ (posedge clk) begin
		if (rst) begin
			state <= `DivFree;
			result_o <= {`ZeroWord,`ZeroWord};
			ready_o <= `DivResultNotReady;
		end else begin
			case(state)
			
				`DivFree: begin			//除法器空闲
					if (start_i == `DivStart && annul_i == 1'b0) begin
						if(opdata2_i == `ZeroWord) begin			//如果除数为0
							state <= `DivByZero;
						end else begin
							state <= `DivOn;					//除数不为0
							cnt <= 6'b000000;
							if(signed_div_i == 1'b1 && opdata1_i[31] == 1'b1) begin			//被除数为负数
								temp_op1 = ~opdata1_i + 1;
							end else begin
								temp_op1 = opdata1_i;
							end
							if (signed_div_i == 1'b1 && opdata2_i[31] == 1'b1 ) begin			//除数为负数
								temp_op2 = ~opdata2_i + 1;
							end else begin
								temp_op2 = opdata2_i;
							end
							dividend <= {`ZeroWord, `ZeroWord};
							dividend[32: 1] <= temp_op1;
							divisor <= temp_op2;
						end
					end else begin
						ready_o <= `DivResultNotReady;
						result_o <= {`ZeroWord, `ZeroWord};
					end
				end
				
				`DivByZero: begin			//除数为0
					dividend <= {`ZeroWord, `ZeroWord};
					state <= `DivEnd;
				end
				
				`DivOn: begin				//除数不为0
					if(annul_i == 1'b0) begin			//进行除法运算
						if(cnt != 6'b100000) begin
							if (div_temp[32] == 1'b1) begin
								dividend <= {dividend[63:0],1'b0};
							end else begin
								dividend <= {div_temp[31:0],dividend[31:0], 1'b1};
							end
							cnt <= cnt + 1;		//除法运算次数
						end	else begin
							if ((signed_div_i == 1'b1) && ((opdata1_i[31] ^ opdata2_i[31]) == 1'b1)) begin
								dividend[31:0] <= (~dividend[31:0] + 1);
							end
							if ((signed_div_i == 1'b1) && ((opdata1_i[31] ^ dividend[64]) == 1'b1)) begin
								dividend[64:33] <= (~dividend[64:33] + 1);
							end
							state <= `DivEnd;
							cnt <= 6'b000000;
						end
					end else begin	
						state <= `DivFree;
					end
				end
				
				`DivEnd: begin			//除法结束
					result_o <= {dividend[64:33], dividend[31:0]};
					ready_o <= `DivResultReady;
					if (start_i == `DivStop) begin
						state <= `DivFree;
						ready_o <= `DivResultNotReady;
						result_o <= {`ZeroWord, `ZeroWord};
					end
				end
				
			endcase
		end
	end


endmodule