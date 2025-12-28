//////////////////////////////////////////////////////////////////////////////////
// 文件名: EX.v
// 模块名: 执行阶段 (Execution)
// 功能: 执行各种算术逻辑运算，包括ALU运算、乘法、除法等
//      控制数据存储器访问，实现数据转发逻辑
//
// 改动说明：
// 1. 新增数据转发总线输出 (ex_to_id)
//    目的：向译码阶段转发执行结果，用于解决数据冒险
//    改动：将ALU运算结果通过37位总线转发给译码阶段，供后续指令使用
//
// 2. 新增HI/LO寄存器数据转发 (hilo_ex_to_id)
//    目的：支持HI/LO特殊寄存器的转发机制
//    改动：将HI/LO寄存器的写使能和数据通过66位总线转发给译码阶段
//
// 3. 新增流水线暂停请求 (stallreq_from_ex)
//    目的：处理乘法和除法运算的多周期需求
//    改动：当执行乘法或除法时，请求流水线暂停直到运算完成
//
// 4. 新增Load指令检测 (ex_is_load)
//    目的：向译码阶段提供Load指令信息，用于数据冒险检测
//    改动：检测当前指令是否为LW指令，输出给译码阶段用于冒险判断
//
// 5. 新增字节/半字访存支持
//    目的：支持SB/SH/LB/LBU/LH/LHU指令的数据格式化
//    改动：根据访存地址和指令类型生成正确的字节使能信号和数据格式
//
// 6. 扩展数据总线宽度
//    目的：支持新增的控制信号传递
//    改动：EX_TO_MEM_WD从76位扩展到80位，增加数据读使能信号
//////////////////////////////////////////////////////////////////////////////////

`include "lib/defines.vh"

module EX(
    // 时钟和复位信号
    input wire clk,                    // 系统时钟
    input wire rst,                    // 复位信号，低电平有效

    // 流水线控制信号
    // input wire flush,               // 流水线冲刷信号 (保留，暂时未使用)
    input wire [`StallBus-1:0] stall,  // 流水线暂停控制总线

    // 输入数据总线
    input wire [`ID_TO_EX_WD-1:0] id_to_ex_bus,  // 译码到执行阶段的数据总线

    // 输出数据总线
    output wire [`EX_TO_MEM_WD-1:0] ex_to_mem_bus,  // 执行到访存阶段的数据总线

    // 数据存储器接口信号
    output wire data_sram_en,          // 数据存储器使能信号
    output wire [3:0] data_sram_wen,   // 数据存储器写使能信号 (字节使能)
    output wire [31:0] data_sram_addr, // 数据存储器地址
    output wire [37:0] ex_to_id,       // 执行阶段到译码阶段的数据转发总线 (新增)
    output wire [31:0] data_sram_wdata,// 数据存储器写数据

    // 流水线控制输出
    output wire stallreq_from_ex,      // 执行阶段的暂停请求信号 (新增)
    output wire ex_is_load,            // 执行阶段是否为Load指令 (新增，用于数据冒险检测)

    // HI/LO寄存器数据转发
    output wire [65:0] hilo_ex_to_id   // 执行阶段的HI/LO寄存器数据转发总线 (新增)
);
   
    //////////////////////////////////////////////////////////////////////////////////
    // 内部寄存器和流水线控制逻辑
    //////////////////////////////////////////////////////////////////////////////////

    // 执行阶段流水线寄存器：存储译码阶段传递过来的数据
    reg [`ID_TO_EX_WD-1:0] id_to_ex_bus_r;

    // 执行阶段流水线寄存器更新逻辑
    // 控制译码阶段数据的锁存和流水线暂停处理
    always @ (posedge clk) begin
        if (rst) begin
            // 复位时清空流水线寄存器
            id_to_ex_bus_r <= `ID_TO_EX_WD'b0;
        end
        // else if (flush) begin
        //     // 流水线冲刷时也清空寄存器 (暂时未使用)
        //     id_to_ex_bus_r <= `ID_TO_EX_WD'b0;
        // end
        else if (stall[2]==`Stop && stall[3]==`NoStop) begin
            // 当执行阶段暂停但访存阶段可以继续时，清空流水线寄存器
            // 这是为了避免流水线冒泡时传递无效数据
            id_to_ex_bus_r <= `ID_TO_EX_WD'b0;
        end
        else if (stall[2]==`NoStop) begin
            // 正常情况下，锁存译码阶段的数据
            id_to_ex_bus_r <= id_to_ex_bus;
        end
        // 如果执行阶段暂停，保持当前数据不变
    end
    

    //////////////////////////////////////////////////////////////////////////////////
    // 内部信号声明和数据解包
    //////////////////////////////////////////////////////////////////////////////////

    // 执行阶段处理的数据和控制信号
    wire [31:0] ex_pc, inst;           // 当前指令的PC值和指令码
    wire [11:0] alu_op;                // ALU操作控制信号
    wire [2:0] sel_alu_src1;           // ALU第一个操作数选择控制
    wire [3:0] sel_alu_src2;           // ALU第二个操作数选择控制
    wire data_ram_en;                  // 数据存储器使能
    wire [3:0] data_ram_wen, data_ram_readen; // 数据存储器写/读使能
    wire rf_we;                        // 寄存器堆写使能
    wire [4:0] rf_waddr;               // 寄存器堆写地址
    wire sel_rf_res;                   // 寄存器写数据选择 (0:ALU结果, 1:Load结果)
    wire [31:0] reg_read_data1, reg_read_data2;  // 从寄存器堆读取的操作数
    reg is_in_delayslot;               // 延迟槽标志 (暂时未使用)

    // 从译码到执行阶段的总线解包各个控制信号和数据
    assign {
        data_ram_readen,    // 168:165: 数据存储器读使能 (新增)
        inst_mthi,         // 164: MTHI指令 (新增)
        inst_mtlo,         // 163: MTLO指令 (新增)
        inst_multu,        // 162: 无符号乘法指令 (新增)
        inst_mult,         // 161: 有符号乘法指令 (新增)
        inst_divu,         // 160: 无符号除法指令 (新增)
        inst_div,          // 159: 有符号除法指令 (新增)
        ex_pc,             // 148:117: 当前指令PC值
        inst,              // 116:85: 指令码
        alu_op,            // 84:73: ALU操作控制 (12位)
        sel_alu_src1,      // 72:70: ALU操作数1选择 (3位)
        sel_alu_src2,      // 69:66: ALU操作数2选择 (4位)
        data_ram_en,       // 65: 数据存储器使能
        data_ram_wen,      // 64:61: 数据存储器写使能
        rf_we,             // 60: 寄存器写使能
        rf_waddr,          // 59:55: 寄存器写地址
        sel_rf_res,        // 54: 寄存器写数据选择
        reg_read_data1,         // 53:22: 操作数1
        reg_read_data2          // 21:0: 操作数2
    } = id_to_ex_bus_r;

    // Load指令检测：用于数据冒险检测
    // LW指令的操作码是6'b100011 (35)
    assign ex_is_load = (inst[31:26] == 6'b10_0011) ? 1'b1 : 1'b0;


    //////////////////////////////////////////////////////////////////////////////////
    // 立即数扩展和ALU操作数准备
    //////////////////////////////////////////////////////////////////////////////////

    // 立即数扩展：将指令中的16位立即数扩展为32位
    wire [31:0] imm_sign_extend, imm_zero_extend, sa_zero_extend;

    assign imm_sign_extend = {{16{inst[15]}}, inst[15:0]};  // 有符号扩展 (I型指令)
    assign imm_zero_extend = {16'b0, inst[15:0]};           // 零扩展 (逻辑运算指令)
    assign sa_zero_extend = {27'b0, inst[10:6]};            // sa字段零扩展 (移位指令)

    // ALU操作数选择
    wire [31:0] alu_src1, alu_src2;     // ALU的两个输入操作数
    wire [31:0] alu_result, ex_result;  // ALU运算结果

    // ALU第一个操作数选择
    assign alu_src1 = sel_alu_src1[1] ? ex_pc :           // PC值 (链接指令)
                      sel_alu_src1[2] ? sa_zero_extend :  // sa字段 (移位指令)
                      reg_read_data1;                      // 寄存器值 (默认)

    // ALU第二个操作数选择
    assign alu_src2 = sel_alu_src2[1] ? imm_sign_extend :  // 有符号扩展立即数
                      sel_alu_src2[2] ? 32'd8 :            // 常量8 (链接指令)
                      sel_alu_src2[3] ? imm_zero_extend :  // 零扩展立即数
                      reg_read_data2;                       // 寄存器值 (默认)

    //////////////////////////////////////////////////////////////////////////////////
    // ALU运算单元实例化
    //////////////////////////////////////////////////////////////////////////////////

    // ALU实例化：执行各种算术逻辑运算
    alu u_alu(
    	.alu_control (alu_op ),      // ALU控制信号，决定运算类型
        .alu_src1    (alu_src1    ), // ALU输入操作数1
        .alu_src2    (alu_src2    ), // ALU输入操作数2
        .alu_result  (alu_result  )  // ALU运算结果输出
    );

    // 执行结果：目前直接使用ALU结果
    // 后续可能扩展为选择ALU结果或乘法/除法结果
    assign ex_result = alu_result;


    
    //////////////////////////////////////////////////////////////////////////////////
    // 输出总线和数据转发逻辑
    //////////////////////////////////////////////////////////////////////////////////

    // 执行到访存阶段的总线：打包所有需要传递给下一阶段的控制信号和数据
    assign ex_to_mem_bus = {
        data_ram_readen,    // 79:76: 数据存储器读使能 (新增)
        ex_pc,             // 75:44: 当前指令PC值
        data_ram_en,       // 43: 数据存储器使能
        data_ram_wen,      // 42:39: 数据存储器写使能
        sel_rf_res,        // 38: 寄存器写数据选择
        rf_we,             // 37: 寄存器写使能
        rf_waddr,          // 36:32: 寄存器写地址
        ex_result          // 31:0: ALU运算结果
    };

    //////////////////////////////////////////////////////////////////////////////////
    // 数据转发总线 (新增) - 实现执行阶段结果的及时传递
    //
    // 改动说明：
    // 1. 实时结果转发
    //    目的：将ALU运算结果立即发送给译码阶段，供后续指令使用
    //    优势：避免等待结果写入寄存器堆，减少流水线冒泡
    //
    // 2. 37位总线格式
    //    位[36]: 写使能 - 指示转发数据是否有效
    //    位[35:31]: 写地址 - 指定哪个寄存器将被更新
    //    位[30:0]: 写数据 - ALU运算结果或转发的数据
    //
    // 3. 转发优先级
    //    目的：在译码阶段选择最新的数据版本
    //    顺序：执行阶段转发 > 访存阶段转发 > 写回阶段转发 > 寄存器堆数据
    //////////////////////////////////////////////////////////////////////////////////
    assign ex_to_id = {
        rf_we,             // 37: 寄存器写使能
        rf_waddr,          // 36:32: 寄存器写地址
        ex_result          // 31:0: 执行结果 (ALU结果)
    };
    //////////////////////////////////////////////////////////////////////////////////
    // 数据存储器接口控制逻辑
    // 处理字节使能和数据格式化，支持不同大小的数据访问
    //////////////////////////////////////////////////////////////////////////////////

    // 数据存储器使能信号直接传递
    assign data_sram_en = data_ram_en;

    // 数据存储器写使能：根据访存类型和地址确定字节使能
    // 支持SB(字节写)和SH(半字写)
    assign data_sram_wen = (data_ram_readen==4'b0101 && ex_result[1:0] == 2'b00) ? 4'b0001  // SB: 地址对齐，写最低字节
                          : (data_ram_readen==4'b0101 && ex_result[1:0] == 2'b01) ? 4'b0010  // SB: 地址+1，写次低字节
                          : (data_ram_readen==4'b0101 && ex_result[1:0] == 2'b10) ? 4'b0100  // SB: 地址+2，写次高字节
                          : (data_ram_readen==4'b0101 && ex_result[1:0] == 2'b11) ? 4'b1000  // SB: 地址+3，写最高字节
                          : (data_ram_readen==4'b0111 && ex_result[1:0] == 2'b00) ? 4'b0011  // SH: 地址对齐，写低半字
                          : (data_ram_readen==4'b0111 && ex_result[1:0] == 2'b10) ? 4'b1100  // SH: 地址+2，写高半字
                          : data_ram_wen;  // 其他情况使用原始写使能

    // 数据存储器地址：使用ALU计算出的有效地址
    assign data_sram_addr = ex_result;

    // 数据存储器写数据格式化：根据字节使能确定写入的数据格式
    assign data_sram_wdata = (data_sram_wen == 4'b1111) ? reg_read_data2                       // SW: 写完整32位
                           : (data_sram_wen == 4'b0001) ? {24'b0, reg_read_data2[7:0]}         // SB: 写最低字节
                           : (data_sram_wen == 4'b0010) ? {16'b0, reg_read_data2[7:0], 8'b0}   // SB: 写次低字节
                           : (data_sram_wen == 4'b0100) ? {8'b0, reg_read_data2[7:0], 16'b0}   // SB: 写次高字节
                           : (data_sram_wen == 4'b1000) ? {reg_read_data2[7:0], 24'b0}         // SB: 写最高字节
                           : (data_sram_wen == 4'b0011) ? {16'b0, reg_read_data2[15:0]}        // SH: 写低半字
                           : (data_sram_wen == 4'b1100) ? {reg_read_data2[15:0], 16'b0}        // SH: 写高半字
                           : 32'b0;                                                        // 默认值
    //////////////////////////////////////////////////////////////////////////////////
    // HI/LO 特殊寄存器处理逻辑
    // 用于存储乘法和除法的结果，以及MTHI/MTLO指令的数据
    //////////////////////////////////////////////////////////////////////////////////

    wire hi_wen, lo_wen;              // HI/LO寄存器写使能
    wire inst_mthi, inst_mtlo;        // MTHI/MTLO指令标志
    wire [31:0] hi_data, lo_data;     // HI/LO寄存器写入数据

    // HI寄存器写使能：乘法、除法和MTHI指令都会写HI寄存器
    assign hi_wen = inst_divu | inst_div | inst_mult | inst_multu | inst_mthi;

    // LO寄存器写使能：乘法、除法和MTLO指令都会写LO寄存器
    assign lo_wen = inst_divu | inst_div | inst_mult | inst_multu | inst_mtlo;

    // HI寄存器数据选择
    assign hi_data = (inst_div | inst_divu)   ? div_result[63:32]   // 除法：余数存储在HI
                   : (inst_mult | inst_multu) ? mul_result[63:32]   // 乘法：高32位存储在HI
                   : (inst_mthi)              ? reg_read_data1       // MTHI：rs寄存器值写入HI
                   : 32'b0;                                         // 默认值

    // LO寄存器数据选择
    assign lo_data = (inst_div | inst_divu)   ? div_result[31:0]    // 除法：商存储在LO
                   : (inst_mult | inst_multu) ? mul_result[31:0]    // 乘法：低32位存储在LO
                   : (inst_mtlo)              ? reg_read_data1       // MTLO：rs寄存器值写入LO
                   : 32'b0;                                         // 默认值  



    // HI/LO寄存器数据转发总线：将HI/LO寄存器信息转发给译码阶段
    assign hilo_ex_to_id = {
        hi_wen,         // 65: HI寄存器写使能
        lo_wen,         // 64: LO寄存器写使能
        hi_data,        // 63:32: HI寄存器写入数据
        lo_data         // 31:0: LO寄存器写入数据
    };


    //截止
    //////////////////////////////////////////////////////////////////////////////////
    // 乘法运算处理模块
    // 使用自定义的32周期移位乘法器，支持有符号和无符号乘法
    //
    // 改动说明：
    // 1. 替换原有乘法器实现
    //    目的：使用更适合FPGA实现的32周期移位乘法器
    //    原有：Booth-Wallace乘法器，组合逻辑实现，延迟大
    //    新有：时序移位乘法器，32个时钟周期完成，适合流水线环境
    //
    // 2. 集成流水线暂停机制
    //    目的：在乘法运算期间暂停流水线，确保运算结果的正确性
    //    改动：通过stallreq_for_mul信号控制流水线暂停，直到乘法完成
    //
    // 3. 支持有符号和无符号乘法
    //    目的：完整支持MIPS指令集中的MULT和MULTU指令
    //    改动：根据指令类型设置signed_mul_o标志，选择运算模式
    //////////////////////////////////////////////////////////////////////////////////

    wire inst_mult, inst_multu;        // 乘法指令标志
    wire [63:0] mul_result;            // 乘法结果 (64位)

    // 注意：原有的Booth-Wallace乘法器代码已被注释，现在使用自定义的32周期移位乘法器
    // 32周期移位乘法器具有更好的时序性能和资源利用率
    //******************************************************************
    reg stallreq_for_mul;
    wire mul_ready_i;
    reg signed_mul_o; //是否是有符号乘法
    reg [31:0] mul_opdata1_o;
    reg [31:0] mul_opdata2_o;
    reg mul_start_o;
    mymul my_mul(
        .rst            (rst           ),
	    .clk            (clk            ),
	    .signed_mul_i   (signed_mul_o     ),
	    .a_o            (mul_opdata1_o      ),
	    .b_o            (mul_opdata2_o      ),
	    .start_i        (mul_start_o      ),
	    .result_o       (mul_result     ),
	    .ready_o        (mul_ready_i     )
    );
    always @ (*) begin
        if (rst) begin
            stallreq_for_mul = `NoStop;
            mul_opdata1_o = `ZeroWord;
            mul_opdata2_o = `ZeroWord;
            mul_start_o = `MulStop;
            signed_mul_o = 1'b0;
        end
        else begin
            stallreq_for_mul = `NoStop;
            mul_opdata1_o = `ZeroWord;
            mul_opdata2_o = `ZeroWord;
            mul_start_o = `MulStop;
            signed_mul_o = 1'b0;
            case ({inst_mult,inst_multu})
                2'b10:begin
                    if (mul_ready_i == `MulResultNotReady) begin
                        mul_opdata1_o = reg_read_data1;
                        mul_opdata2_o = reg_read_data2;
                        mul_start_o = `MulStart;
                        signed_mul_o = 1'b1;
                        stallreq_for_mul = `Stop;
                    end
                    else if (mul_ready_i == `MulResultReady) begin
                        mul_opdata1_o = reg_read_data1;
                        mul_opdata2_o = reg_read_data2;
                        mul_start_o = `MulStop;
                        signed_mul_o = 1'b1;
                        stallreq_for_mul = `NoStop;
                    end
                    else begin
                        mul_opdata1_o = `ZeroWord;
                        mul_opdata2_o = `ZeroWord;
                        mul_start_o = `MulStop;
                        signed_mul_o = 1'b0;
                        stallreq_for_mul = `NoStop;
                    end
                end
                2'b01:begin
                    if (mul_ready_i == `MulResultNotReady) begin
                        mul_opdata1_o = reg_read_data1;
                        mul_opdata2_o = reg_read_data2;
                        mul_start_o = `MulStart;
                        signed_mul_o = 1'b0;
                        stallreq_for_mul = `Stop;
                    end
                    else if (mul_ready_i == `MulResultReady) begin
                        mul_opdata1_o = reg_read_data1;
                        mul_opdata2_o = reg_read_data2;
                        mul_start_o = `MulStop;
                        signed_mul_o = 1'b0;
                        stallreq_for_mul = `NoStop;
                    end
                    else begin
                        mul_opdata1_o = `ZeroWord;
                        mul_opdata2_o = `ZeroWord;
                        mul_start_o = `MulStop;
                        signed_mul_o = 1'b0;
                        stallreq_for_mul = `NoStop;
                    end
                end
                default:begin
                end
            endcase
        end
    end
    //******************************************************************




    //////////////////////////////////////////////////////////////////////////////////
    // 除法运算处理模块
    // 支持有符号和无符号除法运算，需要多个时钟周期完成
    //
    // 改动说明：
    // 1. 保留原有除法器实现
    //    目的：维持与基础版本的兼容性，除法器逻辑相对成熟
    //    改动：保持原有的除法器接口和实现不变
    //
    // 2. 集成流水线暂停机制
    //    目的：除法运算需要多个周期，暂停流水线防止数据冲突
    //    改动：通过stallreq_for_div信号在除法运算期间暂停流水线
    //
    // 3. 支持有符号和无符号除法
    //    目的：完整支持MIPS指令集中的DIV和DIVU指令
    //    改动：根据指令类型设置signed_div_o标志，选择运算模式
    //////////////////////////////////////////////////////////////////////////////////

    wire [63:0] div_result;            // 除法结果 (64位：高32位余数，低32位商)
    wire inst_div, inst_divu;          // 除法指令标志 (有符号/无符号)
    wire div_ready_i;                  // 除法运算完成标志
    reg stallreq_for_div;              // 除法运算时的流水线暂停请求
    // 执行阶段总的暂停请求：乘法或除法运算时需要暂停流水线
    assign stallreq_from_ex = stallreq_for_div | stallreq_for_mul;

    reg [31:0] div_opdata1_o; //被除数
    reg [31:0] div_opdata2_o; //除数
    reg div_start_o;
    reg signed_div_o; //是否是有符号除法

    div u_div(
    	.rst          (rst              ),  //复位
        .clk          (clk              ),  //时钟
        .signed_div_i (signed_div_o     ),  //是否为有符号除法运算，1位有符号
        .opdata1_i    (div_opdata1_o    ),  //被除数
        .opdata2_i    (div_opdata2_o    ),  //除数
        .start_i      (div_start_o      ),  //是否开始除法运算
        .annul_i      (1'b0             ),  //是否取消除法运算，1位取消
        .result_o     (div_result       ),  // 除法结果 64bit
        .ready_o      (div_ready_i      )   // 除法是否结束
    );

    always @ (*) begin
        if (rst) begin
            stallreq_for_div = `NoStop;
            div_opdata1_o = `ZeroWord;
            div_opdata2_o = `ZeroWord;
            div_start_o = `DivStop;
            signed_div_o = 1'b0;
        end
        else begin
            stallreq_for_div = `NoStop;
            div_opdata1_o = `ZeroWord;
            div_opdata2_o = `ZeroWord;
            div_start_o = `DivStop;
            signed_div_o = 1'b0;
            case ({inst_div,inst_divu})
                2'b10:begin
                    if (div_ready_i == `DivResultNotReady) begin
                        div_opdata1_o = reg_read_data1;
                        div_opdata2_o = reg_read_data2;
                        div_start_o = `DivStart;
                        signed_div_o = 1'b1;
                        stallreq_for_div = `Stop;
                    end
                    else if (div_ready_i == `DivResultReady) begin
                        div_opdata1_o = reg_read_data1;
                        div_opdata2_o = reg_read_data2;
                        div_start_o = `DivStop;
                        signed_div_o = 1'b1;
                        stallreq_for_div = `NoStop;
                    end
                    else begin
                        div_opdata1_o = `ZeroWord;
                        div_opdata2_o = `ZeroWord;
                        div_start_o = `DivStop;
                        signed_div_o = 1'b0;
                        stallreq_for_div = `NoStop;
                    end
                end
                2'b01:begin
                    if (div_ready_i == `DivResultNotReady) begin
                        div_opdata1_o = reg_read_data1;
                        div_opdata2_o = reg_read_data2;
                        div_start_o = `DivStart;
                        signed_div_o = 1'b0;
                        stallreq_for_div = `Stop;
                    end
                    else if (div_ready_i == `DivResultReady) begin
                        div_opdata1_o = reg_read_data1;
                        div_opdata2_o = reg_read_data2;
                        div_start_o = `DivStop;
                        signed_div_o = 1'b0;
                        stallreq_for_div = `NoStop;
                    end
                    else begin
                        div_opdata1_o = `ZeroWord;
                        div_opdata2_o = `ZeroWord;
                        div_start_o = `DivStop;
                        signed_div_o = 1'b0;
                        stallreq_for_div = `NoStop;
                    end
                end
                default:begin
                end
            endcase
        end
    end

    // mul_result 和 div_result 可以直接使用
endmodule