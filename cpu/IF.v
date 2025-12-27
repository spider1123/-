//////////////////////////////////////////////////////////////////////////////////
// 文件名: IF.v
// 模块名: 取指阶段 (Instruction Fetch)
// 功能: 负责从指令存储器中取出指令，并计算下一条指令的地址
//      实现程序计数器(PC)的管理和分支跳转逻辑
//////////////////////////////////////////////////////////////////////////////////

`include "lib/defines.vh"

module IF(
    // 时钟和复位信号
    input wire clk,                    // 系统时钟
    input wire rst,                    // 复位信号，低电平有效

    // 流水线控制信号
    input wire [`StallBus-1:0] stall,  // 流水线暂停控制总线

    // 分支控制信号 (保留，暂时未使用)
    // input wire flush,               // 流水线冲刷信号
    // input wire [31:0] new_pc,       // 新的PC值

    // 分支总线输入 (从执行阶段传来)
    input wire [`BR_WD-1:0] br_bus,    // 分支控制总线，包含分支使能和分支地址

    // 输出到译码阶段的总线
    output wire [`IF_TO_ID_WD-1:0] if_to_id_bus,  // 取指到译码阶段的数据总线

    // 指令存储器接口信号
    output wire inst_sram_en,          // 指令存储器使能信号
    output wire [3:0] inst_sram_wen,   // 指令存储器写使能信号 (4位，对应字节使能)
    output wire [31:0] inst_sram_addr, // 指令存储器地址
    output wire [31:0] inst_sram_wdata // 指令存储器写数据 (取指阶段不写入，所以为0)
);
    // 内部寄存器和连线声明
    reg [31:0] pc_reg;        // 程序计数器寄存器，存储当前指令地址
    reg ce_reg;               // 指令存储器使能寄存器，控制是否可以访问指令存储器
    wire [31:0] next_pc;      // 下一条指令的地址
    wire br_e;                // 分支使能信号
    wire [31:0] br_addr;      // 分支目标地址

    // 从分支总线中解包分支使能和分支地址
    assign {
        br_e,                 // 分支使能位
        br_addr               // 分支目标地址
    } = br_bus;

    // 程序计数器更新逻辑
    // 在时钟上升沿更新PC值，支持复位和流水线暂停控制
    always @ (posedge clk) begin
        if (rst) begin
            // 复位时设置PC为初始地址 0xbfbf_fffc
            // 这个地址通常是异常处理入口或程序起始地址
            pc_reg <= 32'hbfbf_fffc;
        end
        else if (stall[0]==`NoStop) begin
            // 当流水线没有暂停时，更新PC为下一条指令地址
            pc_reg <= next_pc;
        end
        // 如果流水线暂停，PC保持不变
    end

    // 指令存储器使能控制逻辑
    // 控制指令存储器的访问使能
    always @ (posedge clk) begin
        if (rst) begin
            // 复位时禁用指令存储器访问
            ce_reg <= 1'b0;
        end
        else if (stall[0]==`NoStop) begin
            // 当流水线没有暂停时，使能指令存储器访问
            ce_reg <= 1'b1;
        end
        // 如果流水线暂停，保持当前使能状态
    end

    // 下一条指令地址计算逻辑
    // 如果有分支跳转，则使用分支地址；否则PC+4 (指令字长为4字节)
    assign next_pc = br_e ? br_addr : pc_reg + 32'h4;


    // 指令存储器接口信号赋值
    assign inst_sram_en = ce_reg;          // 指令存储器使能 = CE寄存器值
    assign inst_sram_wen = 4'b0;           // 写使能始终为0 (取指阶段只读不写)
    assign inst_sram_addr = pc_reg;        // 指令存储器地址 = 当前PC值
    assign inst_sram_wdata = 32'b0;        // 写数据为0 (取指阶段不写入数据)

    // 输出到译码阶段的总线
    // 将指令存储器使能信号和当前PC打包发送给译码阶段
    assign if_to_id_bus = {
        ce_reg,     // 指令存储器使能状态
        pc_reg      // 当前指令地址，用于后续阶段的PC相关计算
    };

endmodule