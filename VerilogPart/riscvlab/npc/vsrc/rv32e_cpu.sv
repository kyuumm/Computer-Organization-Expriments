// RV32E 处理器核心实现 - 修正版（适配 NPC 仿真框架）
module RV32E_CPU (
    input  wire        clock,          // 仿真提供的时钟
    input  wire        reset,          // 复位信号
    output wire [31:0] io_pc,          // 对外输出 PC
    output wire        io_is_mmio      // 对外输出 MMIO 标志
);

    // ============================================================
    // IF 阶段 - 取指
    // ============================================================
    reg [31:0] pc;
    wire [31:0] inst;

    wire        take_branch;
    wire [31:0] branch_target;

    always @(posedge clock) begin
        if (reset)
            pc <= 32'h8000_0000;       // 规定 PC 的初始执行地址为 0x8000_0000
        else if (take_branch)
            pc <= branch_target;
        else
            pc <= pc + 32'h4;
    end

    // 指令存储器（IMem）：通过 DPI-C 行为级模拟内存，调用 pmem_read 获取当前 PC 处的指令
    MemDPIC imem (
        .clk  (clock),
        .en   (1'b1),
        .addr (pc),
        .wmask(8'h0),
        .wdata(32'h0),
        .rdata(inst)
    );

    // 指令追踪：通过 ITraceDPIC 模块将当前的指令执行情况交给仿真框架记录，用于出错时的精准定位
    ITraceDPIC itrace (
        .clk    (clock),
        .pc     (pc),
        .inst   (inst),
        .next_pc(pc + 32'h4)
    );

    // ============================================================
    // ID 阶段 - 译码
    // ============================================================
    wire [6:0] opcode = inst[6:0];
    wire [4:0] rd     = inst[11:7];
    wire [2:0] funct3 = inst[14:12];
    wire [4:0] rs1    = inst[19:15];
    wire [4:0] rs2    = inst[24:20];
    wire [6:0] funct7 = inst[31:25];

    // 立即数扩展
    wire [31:0] imm_i = {{20{inst[31]}}, inst[31:20]};
    wire [31:0] imm_s = {{20{inst[31]}}, inst[31:25], inst[11:7]};
    wire [31:0] imm_b = {{19{inst[31]}}, inst[31], inst[7], inst[30:25], inst[11:8], 1'b0};
    wire [31:0] imm_u = {inst[31:12], 12'h0};
    wire [31:0] imm_j = {{11{inst[31]}}, inst[31], inst[19:12], inst[20], inst[30:21], 1'b0};

    // 寄存器堆（RV32E 规范：仅有 16 个通用寄存器 x0~x15）
    // 因此在读取时，判断寄存器索引是不是属于 0 ~ 15（即 rs1[4] == 0）
    reg [31:0] regfile [0:15];
    wire [31:0] rs1_data, rs2_data;

    // 获取需要参与计算的两个操作数。注意 x0 恒为 0，超出 x15 的访问也通过置0来避免越界
    assign rs1_data = (rs1 == 5'h0) ? 32'h0 :
                      (rs1[4] == 1'b0) ? regfile[rs1[3:0]] : 32'h0;
    assign rs2_data = (rs2 == 5'h0) ? 32'h0 :
                      (rs2[4] == 1'b0) ? regfile[rs2[3:0]] : 32'h0;

    // 写回控制
    reg        reg_we;
    reg [4:0]  reg_waddr;
    reg [31:0] reg_wdata;

    always @(posedge clock) begin
        if (reg_we && reg_waddr != 5'h0 && reg_waddr[4] == 1'b0)
            regfile[reg_waddr[3:0]] <= reg_wdata;
    end

    // 同步寄存器堆到 DiffTest：因为 C++ 无法直接访问 Verilog 内部的 reg 变量，
    // 所以需要在写回时通过 DPI-C 通知仿真环境我们对寄存器的修改，用于 DiffTest
    RegfileDPIC regfile_dpic (
        .clk  (clock),
        .wen  (reg_we),
        .waddr(reg_waddr),
        .wdata(reg_wdata)
    );

    // ============================================================
    // 控制信号（指令类型）
    // ============================================================
    wire is_r_type = (opcode == 7'b0110011);
    wire is_i_type = (opcode == 7'b0010011);
    wire is_s_type = (opcode == 7'b0100011);
    wire is_b_type = (opcode == 7'b1100011);
    wire is_u_type = (opcode == 7'b0110111) || (opcode == 7'b0010111);
    wire is_j_type = (opcode == 7'b1101111);
    wire is_jalr   = (opcode == 7'b1100111);
    wire is_load   = (opcode == 7'b0000011);
    wire is_ebreak = (opcode == 7'b1110011) && (inst[31:20] == 12'h001); // 检查是否遇到了用于断点/停机的 ebreak 指令
    wire reg_write = is_r_type || is_i_type || is_u_type || is_j_type || is_jalr || is_load;

    // load/store 类型细分
    wire is_lb  = is_load && (funct3 == 3'b000);
    wire is_lh  = is_load && (funct3 == 3'b001);
    wire is_lw  = is_load && (funct3 == 3'b010);
    wire is_lbu = is_load && (funct3 == 3'b100);
    wire is_lhu = is_load && (funct3 == 3'b101);

    wire is_sb = is_s_type && (funct3 == 3'b000);
    wire is_sh = is_s_type && (funct3 == 3'b001);
    wire is_sw = is_s_type && (funct3 == 3'b010);

    // ============================================================
    // EX 阶段 - ALU 及操作数准备
    // ============================================================
    reg [31:0] alu_src1, alu_src2;
    reg [3:0]  alu_op;

    // ALU 源1
    always @(*) begin
        if (is_j_type || is_u_type || is_b_type)
            alu_src1 = pc;
        else
            alu_src1 = rs1_data;
    end

    // ALU 源2
    always @(*) begin
        case (opcode)
            7'b0010011: alu_src2 = imm_i;
            7'b0000011: alu_src2 = imm_i;
            7'b0100011: alu_src2 = imm_s;
            7'b1100011: alu_src2 = imm_b;
            7'b0110111: alu_src2 = imm_u;
            7'b0010111: alu_src2 = imm_u;
            7'b1100111: alu_src2 = imm_i;
            7'b1101111: alu_src2 = imm_j;
            default:    alu_src2 = rs2_data;
        endcase
    end

    // ALU 操作码生成（修正：区分 ADD 和 SUB）
    always @(*) begin
        casez ({funct7[5], opcode, funct3})
            // ADD / SUB
            {1'b0, 7'b0110011, 3'b000}: alu_op = 4'b0000;
            {1'b1, 7'b0110011, 3'b000}: alu_op = 4'b0001;
            // ADDI
            {1'b?, 7'b0010011, 3'b000}: alu_op = 4'b0000;
            // SLL / SLLI
            {1'b?, 7'b0110011, 3'b001}: alu_op = 4'b0010;
            {1'b?, 7'b0010011, 3'b001}: alu_op = 4'b0010;
            // SLT / SLTI
            {1'b?, 7'b0110011, 3'b010}: alu_op = 4'b0011;
            {1'b?, 7'b0010011, 3'b010}: alu_op = 4'b0011;
            // SLTU / SLTIU
            {1'b?, 7'b0110011, 3'b011}: alu_op = 4'b0100;
            {1'b?, 7'b0010011, 3'b011}: alu_op = 4'b0100;
            // XOR / XORI
            {1'b?, 7'b0110011, 3'b100}: alu_op = 4'b0101;
            {1'b?, 7'b0010011, 3'b100}: alu_op = 4'b0101;
            // SRL / SRA / SRLI / SRAI
            {1'b0, 7'b0110011, 3'b101}: alu_op = 4'b0110;
            {1'b1, 7'b0110011, 3'b101}: alu_op = 4'b0110;
            {1'b0, 7'b0010011, 3'b101}: alu_op = 4'b0110;
            {1'b1, 7'b0010011, 3'b101}: alu_op = 4'b0110;
            // OR / ORI
            {1'b?, 7'b0110011, 3'b110}: alu_op = 4'b0111;
            {1'b?, 7'b0010011, 3'b110}: alu_op = 4'b0111;
            // AND / ANDI
            {1'b?, 7'b0110011, 3'b111}: alu_op = 4'b1000;
            {1'b?, 7'b0010011, 3'b111}: alu_op = 4'b1000;
            // LUI
            {1'b?, 7'b0110111, 3'b???}: alu_op = 4'b1110;
            // AUIPC
            {1'b?, 7'b0010111, 3'b???}: alu_op = 4'b1111;
            // JAL / JALR
            {1'b?, 7'b1101111, 3'b???}: alu_op = 4'b0000;
            {1'b?, 7'b1100111, 3'b???}: alu_op = 4'b0000;
            default: alu_op = 4'b0000;
        endcase
    end

    // ALU 实现
    reg [31:0] alu_result;
    wire [4:0] shamt = alu_src2[4:0];

    always @(*) begin
        case (alu_op)
            4'b0000: alu_result = alu_src1 + alu_src2;
            4'b0001: alu_result = alu_src1 - alu_src2;
            4'b0010: alu_result = alu_src1 << shamt;
            4'b0011: alu_result = {31'h0, $signed(alu_src1) < $signed(alu_src2)};
            4'b0100: alu_result = {31'h0, alu_src1 < alu_src2};
            4'b0101: alu_result = alu_src1 ^ alu_src2;
            4'b0110: begin
                if (funct7[5])
                    alu_result = $signed(alu_src1) >>> shamt;
                else
                    alu_result = alu_src1 >> shamt;
            end
            4'b0111: alu_result = alu_src1 | alu_src2;
            4'b1000: alu_result = alu_src1 & alu_src2;
            4'b1110: alu_result = alu_src2;                         // LUI
            4'b1111: alu_result = alu_src1 + alu_src2;              // AUIPC
            default: alu_result = 32'h0;
        endcase
    end

    // ============================================================
    // MEM 阶段 - 访存（支持字节/半字写入）
    // ============================================================
    wire [31:0] mem_addr = alu_result;
    wire        mem_en = is_s_type || is_load;
    wire [31:0] mem_rdata;

    reg [7:0]  mem_wmask;
    reg [31:0] mem_wdata_shifted;

    always @(*) begin
        // 写掩码生成
        case (1'b1)
            is_sb: begin
                case (mem_addr[1:0])
                    2'b00: mem_wmask = 8'b0001;
                    2'b01: mem_wmask = 8'b0010;
                    2'b10: mem_wmask = 8'b0100;
                    2'b11: mem_wmask = 8'b1000;
                endcase
            end
            is_sh: begin
                case (mem_addr[1])
                    1'b0: mem_wmask = 8'b0011;
                    1'b1: mem_wmask = 8'b1100;
                endcase
            end
            is_sw: mem_wmask = 8'b1111;
            default: mem_wmask = 8'b0000;
        endcase

        // 写数据移位
        case (1'b1)
            is_sb: begin
                case (mem_addr[1:0])
                    2'b00: mem_wdata_shifted = {24'h0, rs2_data[7:0]};
                    2'b01: mem_wdata_shifted = {16'h0, rs2_data[7:0], 8'h0};
                    2'b10: mem_wdata_shifted = {8'h0, rs2_data[7:0], 16'h0};
                    2'b11: mem_wdata_shifted = {rs2_data[7:0], 24'h0};
                endcase
            end
            is_sh: begin
                case (mem_addr[1])
                    1'b0: mem_wdata_shifted = {16'h0, rs2_data[15:0]};
                    1'b1: mem_wdata_shifted = {rs2_data[15:0], 16'h0};
                endcase
            end
            default: mem_wdata_shifted = rs2_data;
        endcase
    end

    MemDPIC dmem (
        .clk  (clock),
        .en   (mem_en),
        .addr (mem_addr),
        .wmask(mem_wmask),
        .wdata(mem_wdata_shifted),
        .rdata(mem_rdata)
    );

    // MMIO 信号的生成逻辑：物理内存区间是 0x80000000 ~ 0x87FFFFFF，
    // 其他地址会被映射为各类外设。只有在写内存发生且地址在内存区间外时，io_is_mmio 才为 1。
    assign io_is_mmio = is_s_type && (mem_addr < 32'h8000_0000 || mem_addr >= 32'h8800_0000);

    // ============================================================
    // load 数据整理（符号扩展与对齐）
    // ============================================================

    reg [31:0] load_data;   // 改为 reg 类型
    always @(*) begin
        case (1'b1)
            is_lb: begin
                case (mem_addr[1:0])
                    2'b00: load_data = {{24{mem_rdata[7]}}, mem_rdata[7:0]};
                    2'b01: load_data = {{24{mem_rdata[15]}}, mem_rdata[15:8]};
                    2'b10: load_data = {{24{mem_rdata[23]}}, mem_rdata[23:16]};
                    2'b11: load_data = {{24{mem_rdata[31]}}, mem_rdata[31:24]};
                endcase
            end
            is_lbu: begin
                case (mem_addr[1:0])
                    2'b00: load_data = {24'h0, mem_rdata[7:0]};
                    2'b01: load_data = {24'h0, mem_rdata[15:8]};
                    2'b10: load_data = {24'h0, mem_rdata[23:16]};
                    2'b11: load_data = {24'h0, mem_rdata[31:24]};
                endcase
            end
            is_lh: begin
                case (mem_addr[1])
                    1'b0: load_data = {{16{mem_rdata[15]}}, mem_rdata[15:0]};
                    1'b1: load_data = {{16{mem_rdata[31]}}, mem_rdata[31:16]};
                endcase
            end
            is_lhu: begin
                case (mem_addr[1])
                    1'b0: load_data = {16'h0, mem_rdata[15:0]};
                    1'b1: load_data = {16'h0, mem_rdata[31:16]};
                endcase
            end
            is_lw: load_data = mem_rdata;
            default: load_data = 32'h0;
        endcase
    end

    // ============================================================
    // WB 阶段 - 写回
    // ============================================================
    always @(*) begin
        reg_we    = reg_write;
        reg_waddr = rd;
        case (1'b1)
            is_load:     reg_wdata = load_data;   // 使用处理后的数据
            is_j_type:   reg_wdata = pc + 32'h4;
            is_jalr:     reg_wdata = pc + 32'h4;
            is_u_type:   reg_wdata = (opcode == 7'b0110111) ? imm_u : alu_result;
            default:     reg_wdata = alu_result;
        endcase
    end

    // ============================================================
    // 分支与跳转控制
    // ============================================================
    wire branch_cond;
    assign branch_cond = (funct3 == 3'b000) ? (rs1_data == rs2_data) :
                         (funct3 == 3'b001) ? (rs1_data != rs2_data) :
                         (funct3 == 3'b100) ? ($signed(rs1_data) < $signed(rs2_data)) :
                         (funct3 == 3'b101) ? ($signed(rs1_data) >= $signed(rs2_data)) :
                         (funct3 == 3'b110) ? (rs1_data < rs2_data) :
                         (funct3 == 3'b111) ? (rs1_data >= rs2_data) : 1'b0;

    assign take_branch = (is_b_type && branch_cond) || is_j_type || is_jalr;

    assign branch_target = (is_j_type) ? pc + imm_j :
                           (is_jalr)  ? rs1_data + imm_i :
                           (is_b_type) ? pc + imm_b : pc + 32'h4;

    // ============================================================
    // ebreak 处理
    // ============================================================
    // ebreak发生时，会以 a0 寄存器(即 regfile[10]) 的值决定是 Hit Good Trap 还是错误。
    // a0 = 0 表示正常退出，非 0 表示错误退出。
    wire [31:0] a0_val = regfile[10];

    EbreakDPIC ebreak_dpic (
        .clk      (clock),
        .ebreak_en(is_ebreak),
        .a0_val   (a0_val)
    );

    assign io_pc = pc;

endmodule