// ============================================================
// DPI-C 模块集合
// 用途：提供 Verilog 与 C++ 仿真框架之间的交互接口
// 原理：通过 DPI-C 声明，在 Verilog 中直接调用 C++ 函数，实现内存读写、寄存器同步、程序结束和指令追踪
// ============================================================

// ------------------------------------------------------------------
// 3.2.1 内存交互模块 MemDPIC
// 功能：将 Verilog 侧的内存访问请求转发给 C++ 侧模拟的物理内存（或 MMIO）
// 实例化：需要在 CPU 中实例化两次 —— 一次作为指令存储器（IMem），一次作为数据存储器（DMem）
// ------------------------------------------------------------------
module MemDPIC(
    input wire clk,          // 时钟信号，写操作在上升沿触发
    input wire en,           // 存储器使能（读或写）
    input wire [31:0] addr,  // 访问地址
    input wire [7:0] wmask,  // 写掩码（每 bit 对应一个字节，1 表示写入该字节）
    input wire [31:0] wdata, // 写数据（仅在 wmask 非零时有效）
    output reg [31:0] rdata  // 读数据（当 en=1 且 wmask=0 时有效）
);
    // DPI-C 导入：声明 C++ 侧的函数
    import "DPI-C" function int pmem_read(input int raddr);          // 读取物理内存/MMIO
    import "DPI-C" function void pmem_write(input int waddr, input int wdata, input byte wmask);

    // 组合逻辑读：立即返回读取结果
    always @(*) begin
        if (en) begin
            rdata = pmem_read(addr);
        end else begin
            rdata = 0;
        end
    end

    // 时序逻辑写：在时钟上升沿写入（如果使能且掩码非零）
    always @(posedge clk) begin
        if (en && wmask != 0) begin
            pmem_write(addr, wdata, wmask);
        end
    end

endmodule
// ------------------------------------------------------------------
// 3.2.2 寄存器堆同步模块 RegfileDPIC
// 功能：将 CPU 内部的寄存器文件写操作同步到 C++ 侧，供 DiffTest 比对
// 时机：每次寄存器写回时调用 C++ 函数 set_gpr_value，更新参考模型中的寄存器值
// ------------------------------------------------------------------
module RegfileDPIC (
    input clk,               // 时钟信号
    input wen,               // 寄存器写使能
    input [4:0] waddr,       // 写地址（寄存器索引）
    input [31:0] wdata       // 写数据
);
    // DPI-C 导入：C++ 函数，用于设置参考模型的寄存器值
    import "DPI-C" function void set_gpr_value(input int idx, input int value);

    // 在时钟上升沿，如果发生有效的寄存器写且不是 x0，则通知 C++ 侧更新
    always @(posedge clk) begin
        if (wen && waddr != 0) begin
            // {27'b0, waddr} 将 5 位地址扩展为 32 位整数传递给 C++
            set_gpr_value({27'b0, waddr}, wdata);
        end
    end

endmodule


// ------------------------------------------------------------------
// 3.2.3 程序结束与异常模块 EbreakDPIC
// 功能：处理 ebreak 指令，通知 C++ 仿真框架程序已终止，并传递退出码
// 退出码约定：a0_val == 0 表示正常结束（HIT GOOD TRAP），非零表示错误（HIT BAD TRAP）
// ------------------------------------------------------------------
module EbreakDPIC (
    input wire clk,          // 时钟信号
    input wire ebreak_en,    // 当前指令是否为 ebreak
    input [31:0] a0_val      // 寄存器 a0 的值，作为退出码
);
    // DPI-C 导入：C++ 函数，处理 ebreak 事件
    import "DPI-C" function void npc_ebreak(input int code);

    // 在 ebreak 指令执行的时钟上升沿，调用 C++ 回调函数
    always @(posedge clk) begin
        if (ebreak_en) begin
            npc_ebreak(a0_val);
        end
    end
endmodule


// ------------------------------------------------------------------
// 3.2.4 轨迹记录模块 ITraceDPIC
// 功能：将每条指令的 PC、机器码和下一条 PC 发送到 C++ 侧，用于指令追踪（ITRACE）
// 用途：记录执行指令序列，支持环形缓冲区，在出错时自动打印最后若干条指令
// ------------------------------------------------------------------
module ITraceDPIC (
    input clk,               // 时钟信号
    input [31:0] pc,         // 当前指令地址
    input [31:0] inst,       // 当前指令的机器码
    input [31:0] next_pc     // 下一条指令地址（通常为 pc+4 或跳转目标）
);
    // DPI-C 导入：C++ 函数，用于记录指令信息
    import "DPI-C" function void npc_itrace(input int pc, input int next_pc, input int inst);

    // 在每条指令执行后（时钟上升沿），将信息传给 C++ 侧
    always @(posedge clk) begin
        if (pc != 0) begin          // 避免复位时零地址的无意义记录
            npc_itrace(pc, next_pc, inst);
        end
    end

endmodule