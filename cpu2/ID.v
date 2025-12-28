//////////////////////////////////////////////////////////////////////////////////
// 文件名: ID.v
// 模块名: 译码阶段 (Instruction Decode)
// 功能: 对指令进行译码，生成各种控制信号，包括ALU操作、寄存器读写、访存控制等
//      实现数据冒险检测和分支跳转判断逻辑
//
// 改动说明：
// 1. 新增数据转发总线输入 (ex_to_id, mem_to_id, wb_to_id)
//    目的：实现数据转发机制，减少流水线暂停，提高CPU性能
//    改动：从后续流水线阶段接收已经计算出的结果，用于当前指令的源操作数选择
//
// 2. 新增HI/LO寄存器支持
//    目的：支持乘法和除法指令的特殊寄存器访问
//    改动：添加hilo_ex_to_id输入，处理MFHI/MFLO指令的数据选择逻辑
//
// 3. 新增数据冒险检测逻辑
//    目的：检测Load指令后的数据依赖冲突
//    改动：添加stallreq_from_id输出，当发现Load-Use冒险时请求流水线暂停
//
// 4. 扩展数据总线宽度
//    目的：支持新增的控制信号传递
//    改动：ID_TO_EX_WD从159位扩展到169位
//////////////////////////////////////////////////////////////////////////////////

`include "lib/defines.vh"

module ID(
    // 时钟和复位信号
    input wire clk,                    // 系统时钟
    input wire rst,                    // 复位信号，低电平有效

    // 流水线控制信号
    // input wire flush,               // 流水线冲刷信号 (保留，暂时未使用)
    input wire [`StallBus-1:0] stall,  // 流水线暂停控制总线
    input wire ex_is_load,             // 执行阶段是否存在Load指令 (用于数据冒险检测)
    output wire stall_request,         // 译码阶段暂停请求信号

    // 输入数据总线
    input wire [`IF_TO_ID_WD-1:0] if_to_id_bus,  // 取指到译码阶段的数据总线

    input wire [31:0] inst_sram_rdata, // 指令存储器读出的指令数据

    input wire [`WB_TO_RF_WD-1:0] wb_to_rf_bus,  // 写回阶段到寄存器堆的数据总线

    // 数据转发总线 (新增，用于解决数据冒险)
    input wire [37:0] ex_to_id,        // 执行阶段到译码阶段的数据转发总线
    input wire [37:0] mem_to_id,       // 访存阶段到译码阶段的数据转发总线
    input wire [37:0] wb_to_id,        // 写回阶段到译码阶段的数据转发总线

    input wire [65:0] hilo_ex_to_id,   // 执行阶段的HI/LO寄存器数据转发总线

    // 输出控制总线
    output wire [`ID_TO_EX_WD-1:0] id_to_ex_bus,  // 译码到执行阶段的数据总线

    output wire [`BR_WD-1:0] br_bus,   // 分支控制总线，输出给取指阶段
    output wire stallreq_from_id       // 译码阶段的暂停请求信号
);

    //////////////////////////////////////////////////////////////////////////////////
    // 内部寄存器和连线声明
    //////////////////////////////////////////////////////////////////////////////////

    // 流水线寄存器：存储取指阶段传递过来的数据
    reg [`IF_TO_ID_WD-1:0] if_to_id_bus_r;  // 取指到译码阶段的数据寄存器

    // 指令和PC相关信号
    wire [31:0] inst;           // 当前要译码的指令
    wire [31:0] id_pc;          // 当前指令的PC值
    wire inst_sram_enable;      // 指令存储器使能信号

    // 写回阶段到寄存器堆的数据解包 (用于寄存器写回)
    wire wb_rf_we;              // 写回阶段的寄存器写使能
    wire [4:0] wb_rf_waddr;     // 写回阶段的寄存器写地址
    wire [31:0] wb_rf_wdata;    // 写回阶段的寄存器写数据

    // 数据转发相关信号 (新增，用于解决数据冒险)
    wire wb_id_we;              // 写回阶段的数据转发写使能
    wire [4:0] wb_id_waddr;     // 写回阶段的数据转发写地址
    wire [31:0] wb_id_wdata;    // 写回阶段的数据转发写数据

    wire mem_id_we;             // 访存阶段的数据转发写使能
    wire [4:0] mem_id_waddr;    // 访存阶段的数据转发写地址
    wire [31:0] mem_id_wdata;   // 访存阶段的数据转发写数据

    reg pipeline_stall_flag;    // 流水线暂停控制标志位
    wire ex_id_we;              // 执行阶段的数据转发写使能
    wire [4:0] ex_id_waddr;     // 执行阶段的数据转发写地址
    wire [31:0] ex_id_wdata;    // 执行阶段的数据转发写数据

    //////////////////////////////////////////////////////////////////////////////////
    // 流水线控制逻辑
    //////////////////////////////////////////////////////////////////////////////////

    // 译码阶段流水线寄存器更新逻辑
    // 控制取指阶段数据的锁存和流水线暂停处理
    always @ (posedge clk) begin
        if (rst) begin
            // 复位时清空流水线寄存器
            if_to_id_bus_r <= `IF_TO_ID_WD'b0;
        end
        // else if (flush) begin
        //     // 流水线冲刷时也清空寄存器 (暂时未使用)
        //     ic_to_id_bus <= `IC_TO_ID_WD'b0;
        // end
        else if (stall[1]==`Stop && stall[2]==`NoStop) begin
            // 当译码阶段暂停但执行阶段可以继续时，清空流水线寄存器
            // 这是为了避免流水线冒泡时传递无效数据
            if_to_id_bus_r <= `IF_TO_ID_WD'b0;
        end
        else if (stall[1]==`NoStop) begin
            // 正常情况下，锁存取指阶段的数据
            if_to_id_bus_r <= if_to_id_bus;
        end
        // 如果译码阶段暂停，保持当前数据不变
    end

    // 指令数据选择逻辑 (新增)
    // 用于处理流水线暂停时的指令数据选择
    always @(posedge clk) begin
        if (stall[1]==`Stop) begin
            // 当译码阶段暂停时，设置标志位
            pipeline_stall_flag <= 1'b1;
        end
        else begin
            // 正常运行时清除标志位
            pipeline_stall_flag <= 1'b0;
        end
    end

    // 指令数据选择器
    // 当流水线暂停时，使用之前锁存的指令；否则使用新的指令数据
    assign inst = (pipeline_stall_flag) ? inst : inst_sram_rdata;

    //assign inst = inst_sram_rdata;

    //////////////////////////////////////////////////////////////////////////////////
    // 数据总线解包逻辑
    //////////////////////////////////////////////////////////////////////////////////

    // 从取指阶段总线解包出指令使能信号和PC值
    assign {
        inst_sram_enable,         // 指令存储器使能信号
        id_pc       // 当前指令的PC值
    } = if_to_id_bus_r;

    // 从写回阶段到寄存器堆的总线解包
    assign {
        wb_rf_we,      // 写回阶段的寄存器写使能
        wb_rf_waddr,   // 写回阶段的寄存器写地址
        wb_rf_wdata    // 写回阶段的寄存器写数据
    } = wb_to_rf_bus;

    // 数据转发总线解包 (新增，用于解决数据冒险)
    assign {
        wb_id_we,      // 写回阶段的数据转发写使能
        wb_id_waddr,   // 写回阶段的数据转发写地址
        wb_id_wdata    // 写回阶段的数据转发写数据
    } = wb_to_id;

    assign {
        mem_id_we,     // 访存阶段的数据转发写使能
        mem_id_waddr,  // 访存阶段的数据转发写地址
        mem_id_wdata   // 访存阶段的数据转发写数据
    } = mem_to_id;

    assign {
        ex_id_we,      // 执行阶段的数据转发写使能
        ex_id_waddr,   // 执行阶段的数据转发写地址
        ex_id_wdata    // 执行阶段的数据转发写数据
    } = ex_to_id;

    //////////////////////////////////////////////////////////////////////////////////
    // MIPS指令字段解码
    //////////////////////////////////////////////////////////////////////////////////

    // 指令各个字段的解码
    wire [5:0] opcode;        // 操作码 (31:26位)
    wire [4:0] rs, rt, rd, sa; // 寄存器字段: rs(25:21), rt(20:16), rd(15:11), sa(10:6)
    wire [5:0] func;          // 功能码 (5:0位，用于R型指令)
    wire [15:0] imm;          // 立即数字段 (15:0位)
    wire [25:0] instr_index;  // 跳转指令索引字段 (25:0位)
    wire [19:0] code;         // 异常码字段 (25:6位，部分指令使用)
    wire [4:0] base;          // 基址寄存器 (25:21位，Load/Store指令使用)
    wire [15:0] offset;       // 偏移量字段 (15:0位，Load/Store指令使用)
    wire [2:0] sel;           // 选择字段 (2:0位)

    //////////////////////////////////////////////////////////////////////////////////
    // 解码器输出信号和控制信号定义
    //////////////////////////////////////////////////////////////////////////////////

    // 解码器输出：将操作码和功能码转换为独热码，便于指令识别
    wire [63:0] op_d, func_d;      // 操作码和功能码的64位独热码输出
    wire [31:0] rs_d, rt_d, rd_d, sa_d; // 寄存器字段的32位独热码输出

    // ALU操作数选择控制信号
    wire [2:0] sel_alu_src1;       // ALU第一个操作数选择控制 (3位)
    wire [3:0] sel_alu_src2;       // ALU第二个操作数选择控制 (4位)
    wire [11:0] alu_op;            // ALU操作控制信号 (12位)

    // 数据存储器访问控制信号
    wire data_ram_en;              // 数据存储器使能信号
    wire [3:0] data_ram_wen;       // 数据存储器写使能信号 (4位，对应字节使能)
    wire [3:0] data_ram_readen;    // 数据存储器读使能信号 (新增)

    // 寄存器堆控制信号
    wire rf_we;                    // 寄存器堆写使能
    wire [4:0] rf_waddr;           // 寄存器堆写地址
    wire sel_rf_res;               // 寄存器写数据选择 (0:ALU结果, 1:Load结果)
    wire [2:0] sel_rf_dst;         // 目的寄存器选择控制

    // 寄存器读取数据
    wire [31:0] reg_read_data1, reg_read_data2;    // 从寄存器堆读取的原始数据
    wire [31:0] hazard_resolved_rs_data, hazard_resolved_rt_data;  // 经过数据冒险处理后的数据 (新增)

    //////////////////////////////////////////////////////////////////////////////////
    // HI/LO 特殊寄存器相关逻辑 (新增)
    // 用于支持乘法、除法等操作的HI/LO寄存器访问
    //////////////////////////////////////////////////////////////////////////////////

    wire hi_r, hi_wen, lo_r, lo_wen;  // HI/LO寄存器的读写控制信号
    wire [31:0] hi_data;              // HI寄存器数据
    wire [31:0] lo_data;              // LO寄存器数据
    wire [31:0] hilo_data;            // HI/LO寄存器的当前值

    // 从执行阶段解包HI/LO寄存器相关数据
    assign {
        hi_wen,         // 65: HI寄存器写使能
        lo_wen,         // 64: LO寄存器写使能
        hi_data,        // 63:32: HI寄存器数据
        lo_data         // 31:0: LO寄存器数据
    } = hilo_ex_to_id;

    // HI/LO寄存器读控制信号
    assign hi_r = inst_mfhi;    // MFHI指令：从HI寄存器读取数据
    assign lo_r = inst_mflo;    // MFLO指令：从LO寄存器读取数据
    regfile u_regfile(
    	.clk    (clk    ),
        .raddr1 (rs ),
        .rdata1 (reg_read_data1 ),
        .raddr2 (rt ),
        .rdata2 (reg_read_data2 ),
        .we     (wb_rf_we     ),
        .waddr  (wb_rf_waddr  ),
        .wdata  (wb_rf_wdata  ),

        .hi_r      ( hi_r   ),//新增
        .hi_we     (  hi_wen   ),//新增
        .hi_data   (  hi_data  ),//新增
        .lo_r      (  lo_r   ),//新增
        .lo_we     (   lo_wen   ),//新增
        .lo_data   (   lo_data  ),//新增
        .hilo_data (   hilo_data )//新增
    );
    wire [31:0] mf_data;
    assign mf_data = (inst_mfhi & hi_wen) ? hi_data
                    :(inst_mfhi) ? hilo_data
                    :(inst_mflo & lo_wen) ? lo_data
                    :(inst_mflo) ? hilo_data
                    :(32'b0);
    
    //////////////////////////////////////////////////////////////////////////////////
    // 数据转发选择逻辑 (新增) - 解决数据冒险的核心机制
    // 目的：从后续流水线阶段选择最新的数据，避免使用过时的寄存器值
    // 优先级：HI/LO数据 > 执行阶段转发 > 访存阶段转发 > 写回阶段转发 > 原始寄存器值
    //////////////////////////////////////////////////////////////////////////////////
    assign hazard_resolved_rs_data = (inst_mfhi | inst_mflo) ? mf_data                    // HI/LO指令使用特殊数据
                   :(ex_id_we &(ex_id_waddr==rs))?ex_id_wdata            // 执行阶段结果转发
                   : (mem_id_we &(mem_id_waddr==rs)) ? mem_id_wdata      // 访存阶段结果转发
                   : (wb_id_we &(wb_id_waddr==rs)) ? wb_id_wdata         // 写回阶段结果转发
                   : reg_read_data1;                                     // 默认使用寄存器堆数据
    assign hazard_resolved_rt_data =  (inst_mfhi | inst_mflo) ? mf_data
                   :(ex_id_we &(ex_id_waddr==rt))?ex_id_wdata
                   : (mem_id_we &(mem_id_waddr==rt)) ? mem_id_wdata
                   : (wb_id_we &(wb_id_waddr==rt)) ? wb_id_wdata
                   : reg_read_data2;
//截止
    //////////////////////////////////////////////////////////////////////////////////
    // 指令字段赋值：从32位指令字中提取各个字段
    //////////////////////////////////////////////////////////////////////////////////

    assign opcode = inst[31:26];        // 操作码：指令类型识别
    assign rs = inst[25:21];            // 源寄存器1：通常是第一个操作数
    assign rt = inst[20:16];            // 源寄存器2/目的寄存器：第二个操作数或存储目标
    assign rd = inst[15:11];            // 目的寄存器：R型指令的结果存储位置
    assign sa = inst[10:6];             // 移位量：移位指令的移位位数
    assign func = inst[5:0];            // 功能码：R型指令的具体操作类型
    assign imm = inst[15:0];            // 立即数：I型指令的立即数值
    assign instr_index = inst[25:0];    // 跳转索引：J型指令的跳转目标
    assign code = inst[25:6];           // 异常码：系统调用指令的参数
    assign base = inst[25:21];          // 基址寄存器：Load/Store指令的基址
    assign offset = inst[15:0];         // 偏移量：Load/Store指令的偏移量
    assign sel = inst[2:0];             // 选择字段：特殊指令的参数

    //////////////////////////////////////////////////////////////////////////////////
    // MIPS指令识别逻辑
    // 通过操作码和功能码的组合识别具体的指令类型
    //////////////////////////////////////////////////////////////////////////////////

    // 指令类型定义 (按MIPS指令集分类)
    wire inst_ori, inst_lui, inst_addiu, inst_beq,  // I型和分支指令

    // 以下指令的详细说明：
    // inst_ori:   寄存器rs的值与0扩展至32位的立即数imm按位逻辑或，结果写入寄存器rt
    // inst_lui:   将16位立即数imm写入寄存器rt的高16位，rt的低16位置0
    // inst_addiu: 将寄存器rs的值与有符号扩展至32位的立即数imm相加，结果写入rt寄存器
    // inst_beq:   如果rs==rt则分支，否则顺序执行。分支目标=PC+4 + (offset<<2)
    inst_subu,//将寄存器 rs 的值与寄存器 rt 的值相减，结果写入 rd 寄存器中
    inst_jr,// 无条件跳转。跳转目标为寄存器 rs 中的值
    inst_jal,//无条件跳转。跳转目标由该分支指令对应的延迟槽指令的 PC 的最高 4 位与立即数 instr_index 左移
            //2 位后的值拼接得到。同时将该分支对应延迟槽指令之后的指令的 PC 值保存至第 31 号通用寄存
            //器中。
    inst_lw,//将 base 寄存器的值加上符号扩展后的立即数 offset 得到访存的虚地址，如果地址不是 4 的整数倍
            //则触发地址错例外，否则据此虚地址从存储器中读取连续 4 个字节的值，写入到 rt 寄存器中。
    inst_or,    //寄存器 rs 中的值与寄存器 rt 中的值按位逻辑或，结果写入寄存器 rd 中
    inst_sll,   //由立即数 sa 指定移位量，对寄存器 rt 的值进行逻辑左移，结果写入寄存器 rd 中。
    inst_addu,//将寄存器 rs 的值与寄存器 rt 的值相加，结果写入 rd 寄存器中 
    inst_bne,//如果寄存器 rs 的值不等于寄存器 rt 的值则转移，否则顺序执行。转移目标由立即数 offset 左移 2
              //位并进行有符号扩展的值加上该分支指令对应的延迟槽指令的 PC 计算得到
    inst_xor,//寄存器 rs 中的值与寄存器 rt 中的值按位逻辑异或，结果写入寄存器 rd 中。
    inst_xori,//寄存器 rs 中的值与 0 扩展至 32 位的立即数 imm 按位逻辑异或，结果写入寄存器 rt 中。
    inst_nor,//寄存器 rs 中的值与寄存器 rt 中的值按位逻辑或非，结果写入寄存器 rd 中。
    inst_sw,//将 base 寄存器的值加上符号扩展后的立即数 offset 得到访存的虚地址，如果地址不是 4 的整数倍
            //则触发地址错例外，否则据此虚地址将 rt 寄存器存入存储器中。
    inst_sltu,//将寄存器 rs 的值与寄存器 rt 中的值进行无符号数比较，如果寄存器 rs 中的值小，则寄存器 rd 置 1；
              //否则寄存器 rd 置 0。
    inst_slt,//将寄存器 rs 的值与寄存器 rt 中的值进行有符号数比较，如果寄存器 rs 中的值小，则寄存器 rd 置 1；
             //否则寄存器 rd 置 0。
    inst_slti,//将寄存器 rs 的值与有符号扩展至 32 位的立即数 imm 进行有符号数比较，如果寄存器 rs 中的值小，
              //则寄存器 rt 置 1；否则寄存器 rt 置 0。
    inst_sltiu,//将寄存器 rs 的值与有符号扩展 ．．．．．至 32 位的立即数 imm 进行无符号数比较，如果寄存器 rs 中的值小，
               //则寄存器 rt 置 1；否则寄存器 rt 置 0。
    inst_j,//无条件跳转。跳转目标由该分支指令对应的延迟槽指令的 PC 的最高 4 位与立即数 instr_index 左移
           //2 位后的值拼接得到。
    inst_add,//将寄存器 rs 的值与寄存器 rt 的值相加，结果写入寄存器 rd 中。如果产生溢出，则触发整型溢出例
            //外（IntegerOverflow）。
    inst_addi,//将寄存器 rs 的值与有符号扩展至 32 位的立即数 imm 相加，结果写入 rt 寄存器中。如果产生溢出，
              // 则触发整型溢出例外（IntegerOverflow）。
    inst_sub,//将寄存器 rs 的值与寄存器 rt 的值相减，结果写入 rd 寄存器中。如果产生溢出，则触发整型溢出例
             //外（IntegerOverflow）。
    inst_and,//寄存器 rs 中的值与寄存器 rt 中的值按位逻辑与，结果写入寄存器 rd 中。
    inst_andi,//寄存器 rs 中的值与 0 扩展至 32 位的立即数 imm 按位逻辑与，结果写入寄存器 rt 中。
    inst_sllv,//由寄存器 rs 中的值指定移位量，对寄存器 rt 的值进行逻辑左移，结果写入寄存器 rd 中。
    inst_sra,//由立即数 sa 指定移位量，对寄存器 rt 的值进行算术右移，结果写入寄存器 rd 中。
    inst_srav,//由寄存器 rs 中的值指定移位量，对寄存器 rt 的值进行算术右移，结果写入寄存器 rd 中。
    inst_srl,//由立即数 sa 指定移位量，对寄存器 rt 的值进行逻辑右移，结果写入寄存器 rd 中。
    inst_srlv,//由寄存器 rs 中的值指定移位量，对寄存器 rt 的值进行逻辑右移，结果写入寄存器 rd 中。
    inst_bgez,//如果寄存器 rs 的值大于等于 0 则转移，否则顺序执行。转移目标由立即数 offset 左移 2 位并进行有
              //符号扩展的值加上该分支指令对应的延迟槽指令的 PC 计算得到。
    inst_bgtz,//如果寄存器 rs 的值大于 0 则转移，否则顺序执行。转移目标由立即数 offset 左移 2 位并进行有符号
              //扩展的值加上该分支指令对应的延迟槽指令的 PC 计算得到。
    inst_blez,//如果寄存器 rs 的值小于等于 0 则转移，否则顺序执行。转移目标由立即数 offset 左移 2 位并进行有
              //符号扩展的值加上该分支指令对应的延迟槽指令的 PC 计算得到。
    inst_bltz,//如果寄存器 rs 的值小于 0 则转移，否则顺序执行。转移目标由立即数 offset 左移 2 位并进行有符号
              //扩展的值加上该分支指令对应的延迟槽指令的 PC 计算得到。
    inst_bltzal,//如果寄存器 rs 的值小于 0 则转移，否则顺序执行。转移目标由立即数 offset 左移 2 位并进行有符号
                //扩展的值加上该分支指令对应的延迟槽指令的 PC 计算得到。无论转移与否，将该分支对应延迟槽
                //指令之后的指令的 PC 值保存至第 31 号通用寄存器中。
    inst_bgezal,inst_jalr,inst_div,inst_divu,
    inst_mflo,//将 LO 寄存器的值写入到寄存器 rd 中
    inst_mfhi,//将 HI 寄存器的值写入到寄存器 rd 中
    inst_mult,inst_multu,inst_mthi,inst_mtlo,inst_lb,
    inst_lbu,//将 base 寄存器的值加上符号扩展后的立即数 offset 得到访存的虚地址，据此虚地址从存储器中读
             //取 1 个字节的值并进行 0 扩展，写入到 rt 寄存器中
    inst_lh,//将 base 寄存器的值加上符号扩展后的立即数 offset 得到访存的虚地址，如果地址不是 2 的整数倍
            //则触发地址错例外，否则据此虚地址从存储器中读取连续 2 个字节的值并进行符号扩展，写入到
            //rt 寄存器中。
    inst_lhu,//将 base 寄存器的值加上符号扩展后的立即数 offset 得到访存的虚地址，如果地址不是 2 的整数倍
             //则触发地址错例外，否则据此虚地址从存储器中读取连续 2 个字节的值并进行 0 扩展，写入到 rt
             //寄存器中。
    inst_sb, //将 base 寄存器的值加上符号扩展后的立即数 offset 得到访存的虚地址，据此虚地址将 rt 寄存器的
             //最低字节存入存储器中。
    inst_lsa,
    inst_sh; //将 base 寄存器的值加上符号扩展后的立即数 offset 得到访存的虚地址，如果地址不是 2 的整数倍
             //则触发地址错例外，否则据此虚地址将 rt 寄存器的低半字存入存储器中。
    wire op_add, op_sub, op_slt, op_sltu;
    wire op_and, op_nor, op_or, op_xor;
    wire op_sll, op_srl, op_sra, op_lui;

    //////////////////////////////////////////////////////////////////////////////////
    // 解码器实例化：将二进制编码转换为独热码，便于指令识别
    //////////////////////////////////////////////////////////////////////////////////

    // 操作码解码器：将6位操作码转换为64位独热码
    decoder_6_64 u0_decoder_6_64(
    	.in  (opcode),    // 输入：6位操作码
        .out (op_d)       // 输出：64位独热码，每个位对应一种操作码
    );

    // 功能码解码器：将6位功能码转换为64位独热码 (用于R型指令)
    decoder_6_64 u1_decoder_6_64(
    	.in  (func),      // 输入：6位功能码
        .out (func_d)     // 输出：64位独热码，每个位对应一种功能码
    );

    // 寄存器字段解码器：将5位寄存器编号转换为32位独热码
    decoder_5_32 u0_decoder_5_32(
    	.in  (rs),        // 输入：5位rs字段
        .out (rs_d)       // 输出：32位独热码，对应32个通用寄存器
    );

    decoder_5_32 u1_decoder_5_32(
    	.in  (rt),        // 输入：5位rt字段
        .out (rt_d)       // 输出：32位独热码，对应32个通用寄存器
    );

    
    //////////////////////////////////////////////////////////////////////////////////
    // 指令识别赋值：根据操作码和功能码识别具体指令
    //////////////////////////////////////////////////////////////////////////////////

    // I型指令和分支指令识别
    assign inst_ori     = op_d[6'b00_1101];  // ORI: 按位或立即数指令
    assign inst_lui     = op_d[6'b00_1111];  // LUI: 加载上半立即数
    assign inst_addiu   = op_d[6'b00_1001];  // ADDIU: 加法立即数（无符号）
    assign inst_beq     = op_d[6'b00_0100];  // BEQ: 分支相等

    // R型指令识别 (新增)
    assign inst_subu    = op_d[6'b00_0000] && func_d[6'b10_0011];  // SUBU: 减法（无符号）
    assign inst_jr      = op_d[6'b00_0000] && func_d[6'b00_1000];  // JR: 跳转寄存器
    assign inst_jal     = op_d[6'b00_0011];                        // JAL: 跳转并链接
    assign inst_lw      = op_d[6'b10_0011];                        // LW: 加载字
    assign inst_addu    = op_d[6'b00_0000] && func_d[6'b10_0001];
    assign inst_or      = op_d[6'b00_0000] && func_d[6'b10_0101];
    assign inst_sll     = op_d[6'b00_0000] && func_d[6'b00_0000];
    assign inst_bne     = op_d[6'b00_0101];
    assign inst_xor     = op_d[6'b00_0000] && func_d[6'b10_0110];
    assign inst_xori    = op_d[6'b00_1110];
    assign inst_nor     = op_d[6'b00_0000] && func_d[6'b10_0111];
    assign inst_sw      = op_d[6'b10_1011]; 
    assign inst_sltu    = op_d[6'b00_0000] && func_d[6'b10_1011];
    assign inst_slt     = op_d[6'b00_0000] && func_d[6'b10_1010];
    assign inst_slti    = op_d[6'b00_1010];
    assign inst_sltiu   = op_d[6'b00_1011];
    assign inst_j       = op_d[6'b00_0010]; 
    assign inst_add     = op_d[6'b00_0000] && func_d[6'b10_0000];
    assign inst_addi    = op_d[6'b00_1000];
    assign inst_sub     = op_d[6'b00_0000] && func_d[6'b10_0010];
    assign inst_and     = op_d[6'b00_0000] && func_d[6'b10_0100];
    assign inst_andi    = op_d[6'b00_1100];
    assign inst_sllv    = op_d[6'b00_0000] && func_d[6'b00_0100];
    assign inst_sra     = op_d[6'b00_0000] && func_d[6'b00_0011];
    assign inst_srav    = op_d[6'b00_0000] && func_d[6'b00_0111];
    assign inst_srl     = op_d[6'b00_0000] && func_d[6'b00_0010];
    assign inst_srlv    = op_d[6'b00_0000] && func_d[6'b00_0110];
    assign inst_bgez    = op_d[6'b00_0001] && rt_d[5'b00001];
    assign inst_bgtz    = op_d[6'b00_0111] && rt_d[5'b00000];
    assign inst_blez    = op_d[6'b00_0110] && rt_d[5'b00000];
    assign inst_bltz    = op_d[6'b00_0001] && rt_d[5'b00000];
    assign inst_bltzal  = op_d[6'b00_0001] && rt_d[5'b10000];
    assign inst_bgezal  = op_d[6'b00_0001] && rt_d[5'b10001];
    assign inst_jalr    = op_d[6'b00_0000] && func_d[6'b00_1001];
    assign inst_div     = op_d[6'b00_0000] && func_d[6'b01_1010];
    assign inst_divu    = op_d[6'b00_0000] && func_d[6'b01_1011];
    assign inst_mflo    = op_d[6'b00_0000] && func_d[6'b01_0010];
    assign inst_mfhi    = op_d[6'b00_0000] && func_d[6'b01_0000];
    assign inst_mult    = op_d[6'b00_0000] && func_d[6'b01_1000];
    assign inst_multu   = op_d[6'b00_0000] && func_d[6'b01_1001];
    assign inst_mthi    = op_d[6'b00_0000] && func_d[6'b01_0001];
    assign inst_mtlo    = op_d[6'b00_0000] && func_d[6'b01_0011];
    assign inst_lb      = op_d[6'b10_0000];
    assign inst_lbu     = op_d[6'b10_0100];
    assign inst_lh      = op_d[6'b10_0001];
    assign inst_lhu     = op_d[6'b10_0101];
    assign inst_sb      = op_d[6'b10_1000];
    assign inst_sh      = op_d[6'b10_1001];
    assign inst_lsa     = op_d[6'b01_1100] && func_d[6'b11_0111];
    
    //截止
    //////////////////////////////////////////////////////////////////////////////////
    // ALU操作数选择控制信号生成
    // 控制ALU两个输入操作数的来源
    //////////////////////////////////////////////////////////////////////////////////

    // sel_alu_src1[0]: rs寄存器值 -> ALU输入1
    // 适用于需要使用rs作为第一个操作数的大多数指令
    assign sel_alu_src1[0] = inst_sh | inst_sb | inst_lhu | inst_lh | inst_lbu | inst_bgez |
                            inst_srlv | inst_srav | inst_sllv | inst_andi | inst_and | inst_sub |
                            inst_addi | inst_add | inst_sltiu | inst_slti | inst_slt | inst_sltu |
                            inst_sw | inst_nor | inst_xori | inst_xor | inst_ori | inst_addiu |
                            inst_subu | inst_jr | inst_lw | inst_addu | inst_or | inst_mflo |
                            inst_mfhi | inst_lb | inst_lsa;

    // sel_alu_src1[1]: PC值 -> ALU输入1
    // 适用于链接指令，需要保存返回地址的指令
    assign sel_alu_src1[1] = inst_jal | inst_bltzal | inst_bgezal | inst_jalr;

    // sel_alu_src1[2]: sa字段(移位量)零扩展 -> ALU输入1
    // 适用于立即数移位指令
    assign sel_alu_src1[2] = inst_srl | inst_sra | inst_sll;

    // sel_alu_src2[0]: rt寄存器值 -> ALU输入2
    // 适用于需要使用rt作为第二个操作数的R型指令
    assign sel_alu_src2[0] = inst_lsa | inst_mfhi | inst_mflo | inst_srl | inst_srlv |
                            inst_srav | inst_sra | inst_sllv | inst_and | inst_sub | inst_add |
                            inst_slt | inst_sltu | inst_nor | inst_xor | inst_subu | inst_addu |
                            inst_or | inst_sll | inst_div | inst_divu;
    
    // sel_alu_src2[1]: 立即数有符号扩展 -> ALU输入2
    // 适用于需要16位立即数进行有符号扩展的I型指令
    assign sel_alu_src2[1] = inst_sh | inst_sb | inst_lhu | inst_lh | inst_lbu |
                            inst_addi | inst_sltiu | inst_slti | inst_sw | inst_lui |
                            inst_addiu | inst_lw | inst_lb;

    // sel_alu_src2[2]: 常量32'b8 -> ALU输入2
    // 链接指令中用于计算返回地址 (PC + 8)
    assign sel_alu_src2[2] = inst_jal | inst_bltzal | inst_bgezal | inst_jalr;

    // sel_alu_src2[3]: 立即数零扩展 -> ALU输入2
    // 适用于需要16位立即数进行零扩展的逻辑运算指令
    assign sel_alu_src2[3] = inst_andi | inst_xori | inst_ori;



    //////////////////////////////////////////////////////////////////////////////////
    // ALU操作类型控制信号生成
    //////////////////////////////////////////////////////////////////////////////////

    // 基本ALU操作类型定义
    assign op_add = inst_lsa | inst_sh | inst_sb | inst_lhu | inst_lh | inst_lbu | inst_lb |
                    inst_addi | inst_add | inst_addiu | inst_lw | inst_addu | inst_jal |
                    inst_sw | inst_bltzal | inst_bgezal | inst_jalr;  // 加法操作

    assign op_sub = inst_sub | inst_subu;                           // 减法操作
    assign op_slt = inst_slt | inst_slti;                           // 有符号小于比较
    assign op_sltu = inst_sltu | inst_sltiu;                        // 无符号小于比较
    assign op_and = inst_andi | inst_and | inst_mflo | inst_mfhi;   // 逻辑与操作
    assign op_nor = inst_nor;                                       // 逻辑或非操作
    assign op_or = inst_ori | inst_or;                              // 逻辑或操作
    assign op_xor = inst_xori | inst_xor;                           // 逻辑异或操作
    assign op_sll = inst_sllv | inst_sll;                           // 逻辑左移
    assign op_srl = inst_srl | inst_srlv;                           // 逻辑右移
    assign op_sra = inst_srav | inst_sra;                           // 算术右移
    assign op_lui = inst_lui;                                       // 加载上半立即数

    // 将各个操作类型组合成ALU操作控制字
    // 格式: {add, sub, slt, sltu, and, nor, or, xor, sll, srl, sra, lui}
    assign alu_op = {op_add, op_sub, op_slt, op_sltu,
                     op_and, op_nor, op_or, op_xor,
                     op_sll, op_srl, op_sra, op_lui};

    //////////////////////////////////////////////////////////////////////////////////
    // 访存控制信号生成
    //////////////////////////////////////////////////////////////////////////////////

    // 数据存储器访问使能：所有Load/Store指令都需要访问数据存储器
    assign data_ram_en = inst_sh | inst_sb | inst_lhu | inst_lh | inst_lbu |
                         inst_lw | inst_sw | inst_lb;

    // 数据存储器写使能：只有Store指令才需要写数据存储器
    assign data_ram_wen = inst_sw ? 4'b1111 : 4'b0000;  // SW指令写4字节

    // 数据存储器读使能 (新增)：根据Load指令类型确定读取的字节数和符号扩展方式
    assign data_ram_readen = inst_lw  ? 4'b1111   // LW: 读取4字节有符号
                             : inst_lb  ? 4'b0001   // LB: 读取1字节有符号
                             : inst_lbu ? 4'b0010   // LBU: 读取1字节无符号
                             : inst_lh  ? 4'b0011   // LH: 读取2字节有符号
                             : inst_lhu ? 4'b0100   // LHU: 读取2字节无符号
                             : inst_sb  ? 4'b0101   // SB: 写1字节
                             : inst_sh  ? 4'b0111   // SH: 写2字节
                             : 4'b0000;            // 无访存操作


    //////////////////////////////////////////////////////////////////////////////////
    // 寄存器堆控制信号生成
    //////////////////////////////////////////////////////////////////////////////////

    // 寄存器写使能：所有需要写回结果到寄存器的指令
    assign rf_we = inst_lsa | inst_lhu | inst_lh | inst_lbu | inst_lb | inst_mfhi |
                   inst_mflo | inst_jalr | inst_bgezal | inst_bltzal | inst_srl |
                   inst_srlv | inst_srav | inst_sra | inst_sllv | inst_andi |
                   inst_and | inst_sub | inst_addi | inst_add | inst_sltiu |
                   inst_slti | inst_slt | inst_sltu | inst_nor | inst_xori |
                   inst_xor | inst_sll | inst_ori | inst_lui | inst_addiu |
                   inst_subu | inst_jal | inst_lw | inst_addu | inst_or;

    // 目的寄存器选择控制
    // sel_rf_dst[0]: 结果写入rd寄存器 (R型指令)
    assign sel_rf_dst[0] = inst_lsa | inst_mfhi | inst_mflo | inst_jalr | inst_srl |
                          inst_srlv | inst_srav | inst_sra | inst_sllv | inst_and |
                          inst_sub | inst_add | inst_slt | inst_sltu | inst_nor |
                          inst_xor | inst_subu | inst_addu | inst_or | inst_sll;

    // sel_rf_dst[1]: 结果写入rt寄存器 (I型指令)
    assign sel_rf_dst[1] = inst_lhu | inst_lh | inst_lbu | inst_lb | inst_andi |
                          inst_addi | inst_sltiu | inst_slti | inst_xori | inst_ori |
                          inst_lui | inst_addiu | inst_lw;

    // sel_rf_dst[2]: 结果写入$31寄存器 (链接指令，返回地址寄存器)
    assign sel_rf_dst[2] = inst_jal | inst_bltzal | inst_bgezal;

    // 目的寄存器地址选择：根据sel_rf_dst选择rd、rt或$31
    assign rf_waddr = {5{sel_rf_dst[0]}} & rd     // rd寄存器
                    | {5{sel_rf_dst[1]}} & rt     // rt寄存器
                    | {5{sel_rf_dst[2]}} & 32'd31; // $31寄存器
    
    // 0 from alu_res ; 1 from ld_res
    assign sel_rf_res = 1'b0; 

    //LSA指令 最后一次加指令测试的内容
    wire [31:0] lsa_processed_rs_data;  // LSA指令处理后的rs数据
    assign lsa_processed_rs_data = (inst_lsa & inst[7:6]==2'b11) ? {hazard_resolved_rs_data[27:0] ,4'b0}
                    :(inst_lsa & inst[7:6]==2'b10) ? {hazard_resolved_rs_data[28:0] ,3'b0}
                    :(inst_lsa & inst[7:6]==2'b01) ? {hazard_resolved_rs_data[29:0] ,2'b0}
                    :(inst_lsa & inst[7:6]==2'b00) ? {hazard_resolved_rs_data[30:0] ,1'b0}
                    : hazard_resolved_rs_data;
//大段修改截止
//增加inst_
    assign id_to_ex_bus = {
        data_ram_readen,//168:165
        inst_mthi,      //164
        inst_mtlo,      //163
        inst_multu,     //162
        inst_mult,      //161
        inst_divu,      //160
        inst_div,       //159
        id_pc,          // 158:127
        inst,           // 126:95
        alu_op,         // 94:83
        sel_alu_src1,   // 82:80
        sel_alu_src2,   // 79:76
        data_ram_en,    // 75
        data_ram_wen,   // 74:71
        rf_we,          // 70
        rf_waddr,       // 69:65
        sel_rf_res,     // 64
        lsa_processed_rs_data,         // 63:32
        hazard_resolved_rt_data     // 31:0
    };


    //////////////////////////////////////////////////////////////////////////////////
    // 分支控制逻辑
    //////////////////////////////////////////////////////////////////////////////////

    wire br_e;                    // 分支使能信号
    wire [31:0] br_addr;          // 分支目标地址
    wire rs_eq_rt;                // rs == rt 条件
    wire rs_ge_z, rs_gt_z;        // rs >= 0, rs > 0 条件
    wire rs_le_z, rs_lt_z;        // rs <= 0, rs < 0 条件
    wire [31:0] pc_plus_4;        // PC + 4 (下一条指令地址)

    assign pc_plus_4 = id_pc + 32'h4;

    // 分支条件判断 (新增)
    assign rs_ge_z  = (hazard_resolved_rs_data[31] == 1'b0);                    // rs >= 0 (最高位为0)
    assign rs_gt_z  = (hazard_resolved_rs_data[31] == 1'b0 && hazard_resolved_rs_data != 32'b0); // rs > 0 (最高位为0且不等于0)
    assign rs_le_z  = (hazard_resolved_rs_data[31] == 1'b1 || hazard_resolved_rs_data == 32'b0); // rs <= 0 (最高位为1或等于0)
    assign rs_lt_z  = (hazard_resolved_rs_data[31] == 1'b1);                     // rs < 0 (最高位为1)
    assign rs_eq_rt = (hazard_resolved_rs_data == hazard_resolved_rt_data);      // rs == rt

    // 分支使能判断：多种分支指令的条件组合
    assign br_e = inst_jalr | (inst_bgezal & rs_ge_z) | (inst_bltzal & rs_lt_z) |
                  (inst_bgtz & rs_gt_z) | (inst_bltz & rs_lt_z) | (inst_blez & rs_le_z) |
                  (inst_bgez & rs_ge_z) | (inst_beq & rs_eq_rt) | inst_jr | inst_jal |
                  (inst_bne & !rs_eq_rt) | inst_j;

    // 分支目标地址计算：根据不同分支指令类型计算跳转地址
    assign br_addr = inst_beq ? (pc_plus_4 + {{14{inst[15]}}, inst[15:0], 2'b0})     // BEQ: PC+4 + offset
                    : (inst_jr | inst_jalr) ? (hazard_resolved_rs_data)               // JR/JALR: rs寄存器值
                    : inst_jal ? ({pc_plus_4[31:28], inst[25:0], 2'b0})              // JAL: 跳转到目标地址
                    : inst_j ? ({pc_plus_4[31:28], inst[25:0], 2'b0})                // J: 跳转到目标地址
                    : (inst_bgezal | inst_bltzal | inst_blez | inst_bltz | inst_bgez | inst_bgtz) ?
                      (pc_plus_4 + {{14{inst[15]}}, inst[15:0], 2'b0})               // 条件分支: PC+4 + offset
                    : inst_bne ? (pc_plus_4 + {{14{inst[15]}}, inst[15:0], 2'b0})    // BNE: PC+4 + offset
                    : 32'b0;                                                         // 默认值

    // 将分支使能和分支地址打包成分支总线
    assign br_bus = {
        br_e,       // 分支使能
        br_addr     // 分支目标地址
    };
     


    //////////////////////////////////////////////////////////////////////////////////
    // 数据冒险检测和流水线暂停请求 (新增)
    //
    // 改动说明：
    // 1. Load-Use冒险检测
    //    目的：识别无法通过数据转发解决的数据依赖
    //    原理：当执行阶段执行Load指令时，如果当前指令的源操作数(rs/rt)与
    //         Load指令的目的寄存器相同，则发生Load-Use冒险
    //    解决方案：暂停流水线一个周期，等待Load数据到达写回阶段后再继续
    //
    // 2. 双源操作数检查
    //    目的：MIPS指令可能使用rs和rt两个源寄存器，都需要检查冒险
    //    改动：同时检查rs和rt与Load目的寄存器的冲突
    //////////////////////////////////////////////////////////////////////////////////

    // 译码阶段暂停请求：检测Load指令后的数据冒险
    // 当执行阶段是Load指令且目的寄存器与当前指令的源寄存器冲突时，需要暂停流水线
    assign stallreq_from_id = (ex_is_load && ex_id_waddr == rs) ||  // Load结果写入rs
                              (ex_is_load && ex_id_waddr == rt);     // Load结果写入rt

    assign stall_request = stallreq_from_id;  // 输出给控制模块的暂停请求信号

endmodule