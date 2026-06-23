# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview
This is a RISC-V RV32E CPU implementation project, likely part of an academic computer organization course. The project implements a simplified 5-stage pipelined RISC-V processor (RV32E - the embedded version with 16 registers) using Verilog.

## Architecture
- **CPU Core**: RV32E CPU with 5-stage pipeline (IF-Instruction Fetch, ID-Instruction Decode, EX-Execution, MEM-Memory Access, WB-Write Back)
- **Top Module**: `NPC_Top.sv` integrates the RV32E CPU and provides interface signals
- **Debug Support**: Includes DPIC (Debug Protocol Interface Components) for trace and testing
- **Memory System**: Simple instruction and data memory interfaces

## Build System
The project uses Verilator for simulation and Capstone for DiffTest functionality.

### Common Commands
- **Build Simulator**: `make -C npc sim`
- **Clean Build**: `make -C npc clean`
- **Run Simulation**: After building, run the generated simulator (typically `obj_dir/VNPC_Top`)

### Dependencies
- Verilator (for Verilog simulation)
- Capstone (for DiffTest functionality, built automatically)
- readline library (for interactive simulation)

## Directory Structure
```
npc/                # Main NPC (CPU) implementation
  vsrc/            # Verilog source files
    NPC_Top.sv     # Top-level module
    rv32e_cpu.sv   # RV32E CPU core implementation
  csrc/            # C++ test and support code
  tools/           # External tools including Capstone
abstract-machine/  # Abstract Machine framework
am-kernels/        # AM kernel tests and benchmarks
fceux-am/          # FCEUX-related AM implementation
```

## Development Workflow
1. **Modify Verilog Code**: Edit files in `npc/vsrc/`
2. **Build**: Run `make -C npc sim` to compile and generate simulator
3. **Test**: Run the generated simulator to verify functionality
4. **Debug**: Use trace and DPIC interfaces for debugging

## Key Files
- `npc/vsrc/NPC_Top.sv`: Top-level module integrating the CPU
- `npc/vsrc/rv32e_cpu.sv`: Main RV32E CPU implementation
- `npc/Makefile`: Build configuration and rules
- `npc/csrc/`: C++ test and support code

## Testing Approach
The project uses a combination of:
- Functional simulation with Verilator
- DiffTest functionality using Capstone for reference comparison
- Likely includes AM (Abstract Machine) tests from `am-kernels/`

## Notes
- This is an educational project, so the implementation may be simplified
- The CPU supports basic RISC-V instructions and pipeline stages
- Debug interfaces (DPIC) are included for trace and testing purposes
- The project appears to be part of a computer organization course based on the PDF document present