# 语法解析 — tb_axi_unalign_to_align（TB 阶段）

## 总体

| 文件 | 行数 | 说明 |
|------|------|------|
| sim/tb_axi_unalign_to_align.sv | ~490 | 测试平台（iverilog 兼容简单语法） |
| sim/check_vcd.py | ~160 | VCD 独立分析脚本（Python 标准库） |

## 关键语法（仅复杂/易错部分）

### 1. task 驱动模型（iverilog 兼容）

```systemverilog
task write_txn(input [ADDR_WIDTH-1:0] addr, input [7:0] len, input [ID_WIDTH-1:0] tid);
  integer i;
  reg [7:0] off;
  begin
    ...
    @(posedge clk);
    while (!s_awready) @(posedge clk);
    #1;   // 握手拍后 #1 再修改信号——iverilog 中 initial 进程先于 DUT 采样，
          // 同时间片修改会被 DUT 当拍采到，必须错开
    ...
  end
endtask
```

- **握手模式**：先 `@(posedge clk)` 再检查 ready（标准 master 模型）
- **⚠️ 关键教训**：握手拍后的信号修改必须加 `#1` 延迟（iverilog 的 initial 进程与 DUT always_ff 的执行顺序不可控，同时间片修改会被 DUT 当拍采样）
- 循环变量全部用块内声明 `for (int k = ...)`——全局 `integer j` 会被多个并发进程共享导致踩踏（已踩坑修复）

### 2. 从设备模型（initial + forever）

```systemverilog
initial begin
  d_wact = 1'b0; ...
  forever begin
    @(posedge clk);
    if (d_wact && m_wvalid && m_wready) begin
      for (int k = 0; k < W; k = k + 1)
        mem[d_awaddr + k] <= m_wdata[k*8 +: 8];
      ...
    end
  end
end
```

- 从设备模型用 `initial + forever`（非阻塞赋值保持时序语义）——与主流程 task 同属 initial 进程，采样行为一致（实测 read_txn 无竞态）
- 地址对齐断言（M_AWADDR/M_ARADDR 低 LOG_W 位）在从设备捕获处执行

### 3. 运算符优先级（踩坑）

```systemverilog
// 错误：& 优先级高于 !==，解析为 (mem !== addr) & 0xFF
if (mem[addr + k] !== (addr + k) & 8'hFF) ...
// 正确：加括号
if (mem[addr + k] !== ((addr + k) & 8'hFF)) ...
```

### 4. 内存模型与数据 pattern

- `reg [7:0] mem [0:1023]` 从设备存储，地址 < 1024 直接索引
- 数据 pattern：每字节 = 源字节地址 & 0xFF——写后校验与读期望可逐字节比对
- 读期望 = 从设备 mem 预置值（preload_mem），读回比对实现"回环验证"

## VCD 分析脚本要点（check_vcd.py）

- 纯标准库解析 VCD：`$scope` 栈跟踪 + `$var` 标识码映射 + `#时间戳` + 标量/向量值变化
- 握手计数：valid/ready 变化时刻并集上采样双方同为 1
- **WLAST/RLAST 计数**：寄存器/组合信号跨事务可能保持 1，用「valid && last 同为 1」计数而非边沿
- 期望值与 TB 场景一一对应（写 14 / 读 11）

## 更新记录

| 日期 | 内容 |
|------|------|
| 2026-08-08 | 初版：TB 完成，全部场景 ALL PASS；脚本独立校验通过 |
