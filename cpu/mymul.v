//////////////////////////////////////////////////////////////////////////////////
// 文件名: mymul.v
// 模块名: 32周期移位乘法器 (32-Cycle Shift Multiplier)
// 功能: 实现32位有符号和无符号乘法运算
//      使用移位累加算法，运算周期固定为32个时钟周期
//
// 改动说明：
// 1. 新增模块 (整个mymul.v是新增的)
//    目的：替换原有的组合逻辑Booth-Wallace乘法器，提供时序实现
//    原因：组合逻辑乘法器延迟太大，不适合高速流水线CPU
//
// 2. 32周期移位算法
//    目的：平衡性能和资源消耗，提供可预测的运算延迟
//    原理：使用移位和累加的方式，每次处理乘数的一位
//         32位运算需要32个时钟周期
//
// 3. 支持有符号和无符号运算
//    目的：完整支持MIPS的MULT和MULTU指令
//    实现：通过signed_mul_i控制有符号扩展和符号位处理
//
// 4. 状态机控制
//    目的：协调乘法运算的各个阶段
//    状态：MulFree(空闲) -> MulOn(运算中) -> MulEnd(结束)
//
// 5. 流水线友好设计
//    目的：避免组合逻辑过长导致的时序问题
//    特点：运算期间输出ready_o=0，CPU据此暂停流水线
//////////////////////////////////////////////////////////////////////////////////

`include "lib/defines.vh"

module mymul(
	input wire rst,							//复位
	input wire clk,							//时钟
	input wire signed_mul_i,				//是否为有符号乘法运算，1位有符号
	input wire[31:0] a_o,				//被乘数
	input wire[31:0] b_o,				//乘数
	input wire start_i,						//是否开始乘法运算
	output reg[63:0] result_o,				//乘法运算结果
	output reg ready_o						//乘法运算是否结束
);
reg [31:0] temp_opa,temp_opb;
reg [63:0] pv;
reg [63:0] ap;
reg [5:0] i;//进行到第几位
reg [1:0] state;// 00:空闲  10:开始   11:结束

always @ (posedge clk) begin
		if (rst) begin
			state <= `MulFree;
			result_o <= {`ZeroWord,`ZeroWord};
			ready_o <= `MulResultNotReady;
		end else begin
			case(state)			
				`MulFree: begin			//乘法器空闲
                    if (start_i== `MulStart) begin
                        state <= `MulOn;
                        i <= 6'b00_0000;
					    if(signed_mul_i == 1'b1 && a_o[31] == 1'b1) begin			//被乘数为负数
							temp_opa = ~a_o + 1;
						end else begin
							temp_opa = a_o;
						end
						if(signed_mul_i == 1'b1 && b_o[31] == 1'b1 ) begin			//乘数除数为负数
								temp_opb = ~b_o + 1;
						end else begin
							temp_opb = b_o;
						end
                        ap <= {32'b0,temp_opa};
						ready_o <= `MulResultNotReady;
						result_o <= {`ZeroWord, `ZeroWord};
                        pv <= 64'b0;
                    end
				end				
				
				`MulOn: begin				//乘法运算
                        if(i != 6'b100000) begin
                            if(temp_opb[0]==1'b1) begin
								pv <= pv + ap;
								ap <= {ap[62:0],1'b0};
								temp_opb <= {1'b0,temp_opb[31:1]};
							end
							else begin 
                                ap <= {ap[62:0],1'b0};
								temp_opb <= {1'b0,temp_opb[31:1]};
							end 	
                            i <= i + 1;
                        end
						else begin
							if ((signed_mul_i == 1'b1) && ((a_o[31] ^ b_o[31]) == 1'b1))begin
							    pv <= ~pv + 1;
							end
							state <= `MulEnd;
							i <= 6'b00_0000;
						end
					   
				end
				
				`MulEnd: begin			//乘法结束
					result_o <= pv;
					ready_o <= `MulResultReady;
					if (start_i == `MulStop) begin
						state <= `MulFree;
						ready_o <= `MulResultNotReady;
						result_o <= {`ZeroWord, `ZeroWord};
					end
				end
				
			endcase
		end
	end

endmodule
