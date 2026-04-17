# NPU 仿真说明

本目录提供 4 套版本的 NPU 核仿真入口，并保留 cluster 仿真。

默认一键仿真入口（你要求的第一个版本）：
- Icarus: `sim/NPU/run_iverilog_npu.ps1`
- Vivado: `sim/NPU/run_vivado_npu.tcl`

## 版本清单

1. 可配置版本（默认）
- RTL: `HDL_src/NPU_design/npu_core_tile_4x4.v`
- 特性: `DATAFLOW_MODE=0(OS)` / `1(WS)`
- TB: `sim/NPU/tb_npu_core_tile_4x4.v`

2. OS 独立版本
- RTL: `HDL_src/NPU_design/npu_core_tile_4x4_os.v`
- TB: `sim/NPU/tb_npu_core_tile_4x4_os.v`

3. WS 独立版本
- RTL: `HDL_src/NPU_design/npu_core_tile_4x4_ws.v`
- TB: `sim/NPU/tb_npu_core_tile_4x4_ws.v`

4. 可扩展 Mesh 版本（示例支持 8x8）
- RTL: `HDL_src/NPU_design/npu_core_tile_mesh_cfg.v`
- TB: `sim/NPU/tb_npu_core_tile_mesh_cfg.v`

附加：
- cluster: `HDL_src/NPU_design/npu_core_cluster.v` + `sim/NPU/tb_npu_core_cluster.v`

## 一键仿真命令

在仓库根目录 `D:\FPGA\project_1` 执行。

### A. 默认版本（可配置 OS/WS，当前 TB 默认 OS）

Icarus:
```powershell
powershell -ExecutionPolicy Bypass -File .\picorv32-main\picorv32-main\sim\NPU\run_iverilog_npu.ps1
```

Vivado:
```powershell
vivado -mode batch -source .\picorv32-main\picorv32-main\sim\NPU\run_vivado_npu.tcl
```

### B. OS 独立版本

Icarus:
```powershell
powershell -ExecutionPolicy Bypass -File .\picorv32-main\picorv32-main\sim\NPU\run_iverilog_npu_os.ps1
```

Vivado:
```powershell
vivado -mode batch -source .\picorv32-main\picorv32-main\sim\NPU\run_vivado_npu_os.tcl
```

### C. WS 独立版本

Icarus:
```powershell
powershell -ExecutionPolicy Bypass -File .\picorv32-main\picorv32-main\sim\NPU\run_iverilog_npu_ws.ps1
```

Vivado:
```powershell
vivado -mode batch -source .\picorv32-main\picorv32-main\sim\NPU\run_vivado_npu_ws.tcl
```

### D. 可扩展 Mesh 版本（示例 8x8）

Icarus:
```powershell
powershell -ExecutionPolicy Bypass -File .\picorv32-main\picorv32-main\sim\NPU\run_iverilog_npu_mesh.ps1
```

Vivado:
```powershell
vivado -mode batch -source .\picorv32-main\picorv32-main\sim\NPU\run_vivado_npu_mesh.tcl
```

### E. Cluster 版本

Icarus:
```powershell
powershell -ExecutionPolicy Bypass -File .\picorv32-main\picorv32-main\sim\NPU\run_iverilog_npu_cluster.ps1
```

Vivado:
```powershell
vivado -mode batch -source .\picorv32-main\picorv32-main\sim\NPU\run_vivado_npu_cluster.tcl
```

## 说明

- 默认入口已切到第 1 套（可配置版本）。
- `npu_core_tile_4x4` 在 OS 模式更贴合 GEMM；WS 模式提供权重复用路径，便于卷积/特征图流式场景。
- `npu_core_tile_mesh_cfg` 可通过 `ROWS/COLS` 扩展为 8x8，也支持边界转发端口（`a_east_o` / `b_south_o`）用于多核拼接。

