# 设计方案 — axi_unalign_to_align

> 规模判定：**单模块**（功能单一、单时钟域、逻辑集中于读写两条数据流，无需拆分；总代码约 400 行）

## 功能概述

axi_unalign_to_align 是一个 AXI4 互联转换器。它位于主机与从设备之间，从 AXI Slave 接口接收主机的**非对齐 INCR 突发**（起始字节地址不是 DATA_WIDTH/8 字节边界对齐），将其转换为**地址对齐 + 字节流对齐**的 AXI4 INCR 事务，经 AXI Master 接口发给下游从设备。

转换后目标事务的性质：起始地址向下取整到 W 字节边界；目标侧每一拍的数据从数据线连续字节位置排列；WSTRB 规整（首拍高 (W-off) 字节有效、中间拍全 1、尾拍低 off 字节有效）；突发长度在非对齐时 = 源长度 + 1（源最后一拍的高 off 字节跨入目标新增的尾拍）。

**数据路径为 1 级输出流水**：源握手拍锁存目标拍到输出寄存器，下一拍输出交付；对齐/非对齐均 +1 拍数据延迟（AXI 从设备标准做法，消除同沿组合采样竞态，见"具体实现要点"）。

## 设计思路

### 需求与目标

- 解决什么问题：AXI 允许非对齐起始地址（通过 WSTRB 表达），但部分从设备/互联约定要求**地址对齐且数据位置与地址一致**。本模块把非对齐 INCR 传输转换为完全对齐的传输，下游只需按"地址对齐 + WSTRB"消费字节流。
- 关键性能指标：对齐传输（off=0）零额外周期直通；非对齐传输目标侧每拍 1 拍 + 1 拍尾部；读通道非对齐时数据延迟 +1 拍（字节重排缓冲）。
- 非功能需求：可综合（全同步逻辑）、可移植（纯 SV、无工艺原语）、参数化（DATA_WIDTH/ADDR_WIDTH/ID_WIDTH/USER_WIDTH）、可测试（iverilog 兼容 TB）。

### 方案选型

| 候选方案 | 优点 | 缺点 | 结论 |
|---------|------|------|------|
| A. 仅地址取整（低 log2W 位清零），数据/WSTRB 原样 | 实现几乎为零 | 目标侧数据仍不在低字节位置，WSTRB 仍非连续，"对齐"不彻底，下游仍需支持任意 WSTRB | 不采用 |
| B. 地址取整 + 字节重排（本方案） | 目标侧完全对齐：地址对齐、字节流连续、WSTRB 规整；单突发内完成，无需拆多事务 | 需一拍字节缓冲 + 桶形移位；读通道 +1 拍延迟 | **采用** |
| C. 拆分为多个对齐突发（头部+主体+尾部） | 每个子事务完全规整 | 需要多事务排队、多 B/R 响应管理、ID 处理，复杂度高一个量级，TB 验证沉重 | 不采用 |

**关键技术取舍**：

- **数据重排实现**：用**动态移位**（`wdata_dst = (wdata_src << off*8) | (w_prev >> (W-off)*8)`）而非逐字节 case mux。W=8 时综合为 8 字节桶形移位器，LUT 消耗可接受，代码简洁。推导见"架构设计"。
- **突发长度 +1**：非对齐时目标 ALEN = 源 ALEN + 1。数学推导保证：源有效字节范围 [SA, SA+N·W) 映射到目标有效字节范围 [DA+off, DA+N·W+off) 共需 N+1 拍（首拍 W-off 字节 + 中间 N-1 拍全量 + 尾拍 off 字节）。
- **FSM 编码**：读写各一个 binary 状态机（4 状态内），逻辑简单，无编码收益差异。
- **缓冲存储**：全部用寄存器（仅 1 拍×W 字节 ×2 通道），无需 RAM。
- **单事务在途**：一次只处理一个写事务/一个读事务（B/R 返回后才接受新 AW/AR），天然保序，ID 透传无需重映射。这是本设计的核心简化。

### 架构设计

```
                ┌────────────────────────────────────────────┐
                │          axi_unalign_to_align               │
  主机 ──S_AXI──┤  ┌──────────────┐   ┌──────────────┐        ├──M_AXI── 下游从设备
                │  │ 写通道引擎    │   │ 读通道引擎    │        │
                │  │ (AW/W/B)     │   │ (AR/R)       │        │
                │  └──────────────┘   └──────────────┘        │
                │      clk / rst_n                            │
                └────────────────────────────────────────────┘
```

- **写通道引擎**：AW 地址取整+长度+1 → W 数据字节重排（1 拍缓冲 w_prev + 桶形移位）→ 尾拍 → B 透传。
- **读通道引擎**：AR 地址取整+长度+1 → R 数据字节重排（1 拍缓冲 r_prev，输出延迟 1 拍）→ RLAST 正确映射。
- 读写引擎完全独立（各自的 valid/ready 链、各自的状态机），仅共享 clk/rst_n。

**数据流数学推导（写方向，W=字节数，off=首地址低 log2W 位）**：

- 目标拍 i 的字节 j = 字节地址 DA+i·W+j = 源拍号 ⌊(i·W+j-off)/W⌋，源位置 (i·W+j-off) mod W
  - j ≥ off → 源拍 i 位置 (j-off)
  - j < off（i≥1）→ 源拍 i-1 位置 (j+W-off)
- 因此：`wdata_dst = (wdata_src << off*8) | (w_prev >> (W-off)*8)`
- WSTRB 同构：`wstrb_dst = (wstrb_src << off) | (w_prev_strb >> (W-off))`
- 首拍（w_prev=0 复位值）低 off 字节自动为 0、WSTRB 自动为 0 ✓
- 源拍 N 全部握手完成后，w_prev 中残留源最后一拍的高 off 字节 → 输出尾拍（WVALID=1、WLAST=1、数据 = w_prev 高 off 字节放低字节位、WSTRB 同构）→ 目标拍数 = N+1 ✓

**数据流数学推导（读方向，逆映射）**：

- 源拍 i-1 的字节 = 目标拍 i-1 位置 (off+j)（j < W-off）+ 目标拍 i 位置 (j-(W-off))（j ≥ W-off）
- RTL 时序：目标拍 i 握手时输出源拍 i-1（r_prev = 目标拍 i-1），因此：
  `rdata_src = (r_prev >> off*8) | (rdata_dst << (W-off)*8)`（当前拍低 off 字节放高位、上一拍高 (W-off) 字节放低位）
- 目标拍 0 只缓冲（r_prev <= RDATA）不输出；目标拍 i≥1 握手时输出源拍 i-1；目标拍 N（RLAST）握手时输出源拍 N-1 并 RLAST_src=1

### 具体实现要点

- **off 为运行时事务变量**：AW/AR 握手时采样 `aw_off = S_AWADDR[LOG_W-1:0]` / `ar_off`，写入事务寄存器；移位量动态（桶形移位器）。
- **对齐地址**：`M_AWADDR = {S_AWADDR[ADDR_WIDTH-1:LOG_W], {LOG_W{1'b0}}}`。
- **长度 +1**：`M_AWLEN = S_AWLEN + (|S_AWADDR[LOG_W-1:0])`（握手时源地址稳定，组合计算；注意 AXI 中 ALEN=burst 长度-1）。
- **写通道输出流水（关键结构）**：数据缓冲（w_prev 采样）+ 组合计算（字节重排）+ 输出锁存（w_out_*）**合并于同一个 always_ff 块**。进程内所有非阻塞 RHS 在 NBA 前求值（标准语言语义，任何仿真器保证）——彻底规避 iverilog 对跨进程同沿采样/更新顺序不可控导致的竞态（真实硬件中 w_prev 为 posedge 更新寄存器，组合输出在采样窗口稳定，本无竞态；此结构同时是 AXI 从设备标准做法）。
- **写握手（锁存拍与交付拍分离）**：源拍 i 握手 → 锁存目标拍 i（w_out_valid=1）→ 下一拍起交付（M_WVALID=w_out_valid，与 M_WREADY 握手）。背压：`WREADY_src = (W_ACTIVE) && (w_out_valid ? M_WREADY : 1)`——输出流水未交付完成时源侧暂停。
- **WLAST_dst**：off==0 时锁存 S_WLAST（直通语义）；off>0 时目标 WLAST 在尾拍（W_TAIL 状态锁存尾拍时置 1）。
- **尾拍锁存**：源末拍（WLAST）握手锁存目标拍 N-1 后进入 W_TAIL；目标拍 N-1 交付完成（w_out_valid=0）后锁存尾拍（数据 = w_prev 高 off 字节，W_TAIL 状态无握手 w_prev 稳定）；尾拍交付完成（w_out_valid && M_WREADY && w_out_last）→ W_DONE。
- **读握手**：RREADY_dst = RREADY_src && (r_state==R_ACTIVE)（背压传导）；RVALID_src = RVALID_dst && (r_state==R_ACTIVE) && (off==0 || r_first_done!=0)；RLAST_src = RLAST_dst && (off==0 || r_first_done!=0)。
- **USER 透传**：AWUSER/ARUSER 组合直通；WUSER 与 WDATA 同拍直通（尾拍 WUSER 填 0，因尾拍无对应源拍）；BUSER 直通；RUSER 与 RDATA 同步延迟 1 拍（r_prev_user <= RUSER_dst，off==0 时直通）。
- **复位策略**：异步复位低有效，全部状态/缓冲寄存器复位；状态复位 IDLE、w_prev/r_prev 清零、输出流水清空。
- **无 4KB 问题**：源序列 SA+i·W 合法（不跨 4KB）⟹ 目标序列 DA+i·W = SA-off+i·W 也合法；目标终点 DA+N·W+off-1 = SA+N·W-1 与原终点相同 ✓ 无需检查。
- **首拍 WSTRB 合法性**：源首拍 WSTRB 全 1（非对齐 INCR 首拍的 W 字节均在传输范围内）；目标侧首拍自动为高 (W-off) 位有效（低 off 位为 0，对应源地址之前的填充区）。本设计不校验源 WSTRB 合法性（TB 保证），记局限。
- **iverilog 兼容注意**：动态移位量用 `*8` 而非 `<<3`——aw_off 位宽仅 LOG_W 位，`<<3` 结果被截断为 0。

### 方案优劣分析

**优点**：
1. 目标侧事务完全对齐（地址、字节流、WSTRB 三者一致），下游仅需按地址+WSTRB 消费，无需任何额外能力。
2. 单突发内完成转换，不产生多事务/多响应管理，ID 透传、无重排逻辑。
3. 实现紧凑（桶形移位 + 1 拍缓冲），参数化后自动适配任意 8 的倍数位宽。

**局限**：
1. 单事务在途：写通道在 B 返回前不接受新 AW（AXI 允许超前 AW 发出，此处背压），吞吐受限（无流水重叠）。
2. 读通道非对齐 +1 拍延迟（首拍数据需等待目标第 2 拍到达）。
3. ALEN=255 且非对齐时长度 +1 溢出（8 位截断），不支持；非 INCR 突发（FIXED/WRAP）不检测直接透传（TB 保证只发 INCR）。
4. 无 REGION/锁定信号、无 QoS 加权，仅透传。

**量化对比**（W=8、64 位总线、非对齐突发）：
| 指标 | 方案 B（本方案） | 方案 C（拆分突发） |
|------|----------------|------------------|
| 目标事务数 | 1 | 2~3 |
| 读数据延迟 | +1 拍 | +1~2 拍（多事务排队） |
| 逻辑量（估） | ~400 行 / 30 LUT+16 FF | ~800 行 / 双倍控制逻辑 |
| ID 处理 | 无 | 需要（每子事务） |

### 改进与扩展

- 支持多事务在途（AW 队列 + W 缓冲 FIFO，ID 保持）。
- 支持 WRAP/FIXED（需地址修正与长度重算）。
- 尾部合并优化（相邻事务合并）等，均列入技术债务，不在本版本实现。

## 端口列表

### 全局
| 信号名 | 方向 | 位宽 | 说明 |
|--------|------|------|------|
| clk | input | 1 | 时钟 |
| rst_n | input | 1 | 异步复位，低有效 |

### S_AXI Slave（主机侧，全部 *_i）
AW：S_AWID / S_AWADDR / S_AWLEN / S_AWSIZE / S_AWBURST / S_AWCACHE / S_AWPROT / S_AWQOS / S_AWUSER / S_AWVALID / S_AWREADY
W：S_WDATA / S_WSTRB / S_WUSER / S_WLAST / S_WVALID / S_WREADY
B：S_BID / S_BRESP / S_BUSER / S_BVALID / S_BREADY
AR：S_ARID / S_ARADDR / S_ARLEN / S_ARSIZE / S_ARBURST / S_ARCACHE / S_ARPROT / S_ARQOS / S_ARUSER / S_ARVALID / S_ARREADY
R：S_RID / S_RDATA / S_RRESP / S_RUSER / S_RLAST / S_RVALID / S_RREADY

### M_AXI Master（下游侧，全部 *_o）
同构镜像：M_AWID…/M_WDATA…/M_B…/M_AR…/M_R…（数量与位宽与 S 侧一致）

## 参数列表

| 参数名 | 类型 | 默认值 | 允许范围 | 说明 |
|--------|------|--------|---------|------|
| DATA_WIDTH | int | 64 | 8~1024，8 的倍数 | 数据总线位宽 |
| ADDR_WIDTH | int | 32 | 8~64 | 地址位宽 |
| ID_WIDTH | int | 4 | 1~16 | AXI ID 位宽 |
| USER_WIDTH | int | 1 | 0~64 | USER 信号位宽（透传，不使用） |

localparam：W = DATA_WIDTH/8（字节数）、LOG_W = $clog2(W)、ALEN_W = 8（AXI4 固定）。

## 接口协议与时序

### 握手规则（AXI4 标准，本设计要点）

- **AW/AR**：握手 = S_AWVALID && S_AWREADY。S_AWREADY = M_AWREADY && w_idle（空闲才接受）；M_AWVALID = S_AWVALID && w_idle。握手当拍采样 aw_off。
- **W**：握手 = S_WVALID && S_WREADY。S_WREADY = M_WREADY && (w_state==W_ACTIVE)。目标拍 i（0..N-1）与源拍 i 一一对应握手；尾拍（拍 N）握手 = WVALID_dst(=1) && M_WREADY。
- **B**：S_BVALID = M_BVALID（直通），M_BREADY = S_BREADY。B 握手 → 写事务完成（w_idle=1）。
- **R**：握手 = M_RVALID && RREADY_dst，RREADY_dst = S_RREADY && (r_state==R_ACTIVE)。off>0 时目标拍 0 不输出（只缓冲）、目标拍 i≥1 握手同时完成源拍 i-1 输出；off==0 时完全直通。

### 写通道时序（off>0，N 拍源 → N+1 拍目标）
```
clk      ─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐ ┌─┐
          └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘ └─┘
WVALID_s ──┐____________________________
          └────────────────────────────  (连续 N 拍，源突发)
M_WREADY ───────────────┐   ┌──────┐
                        └───┘      └──── (目标侧偶发背压)
WVALID_d ──┐________┌───────┐___
          └─────────┘       └──┘  (N 拍对应 + 尾拍)
WLAST_d  ───────────────────────────┐___
                                    └──  (尾拍)
```

### 读通道时序（off>0，N+1 拍目标 → N 拍源）
```
M_RVALID ──┐______┌____┌____┌____┌__
          └───────┘    ┘    ┘    ┘  (目标 N+1 拍)
S_RVALID ────────┐____┌____┌____┌__   (延迟 1 拍，N 拍)
                 └────┘    ┘    ┘
S_RLAST  ──────────────────────┐__    (随目标 RLAST)
                               └
```

## 工作流程（逐周期，写通道 off=3、N=4 为例，W=8）

```
周期 0：复位释放。w_state=W_IDLE，w_prev=0，w_idle=1。
周期 1：S_AWVALID=1，M_AWREADY=1，w_idle=1 → AW 握手。采样 aw_off=3。
         M_AWADDR=对齐地址，M_AWLEN=源 ALEN+1。w_state→W_ACTIVE。
周期 2：源拍 0（WVALID=1，M_WREADY=1）握手。WVALID_dst=1，
         WDATA_dst = {WSTRB_src 对应重排} = (WDATA_src<<24)|(w_prev>>40)
         = 源拍 0 数据在字节 3..7，低 3 字节 0（w_prev=0）。w_prev<=WDATA_src。
周期 3：源拍 1 握手。WDATA_dst = (WDATA_src<<24)|(w_prev>>40)
         = 拍 0 字节 5..7（目标字节 0..2）+ 拍 1 字节 0..4（目标字节 3..7）。
         （目标拍 1 = 拍 0 的高 3 字节 + 拍 1 的低 5 字节 ✓）
周期 4~5：同构，源拍 2、3 依次。
周期 5 末：源拍 3（WLAST=1）握手 → 锁存目标拍 3 到 w_out，w_prev<=拍 3，w_state→W_TAIL。
周期 6：目标拍 3 交付（w_out_valid && M_WREADY），w_out_valid=0。
周期 7：锁存尾拍（W_TAIL && !w_out_valid）：w_out_data = w_prev 字节 5..7 放低 3 字节，
         w_out_strb=0b00000111，w_out_last=1。
周期 8：尾拍交付（w_out_valid && M_WREADY && w_out_last）→ w_state→W_DONE。
周期 9：M_BVALID=1，S_BREADY=1 → B 握手。w_idle=1，w_state→W_IDLE。
```

## FSM 详细设计

### 写通道（w_state）
| 状态 | 编码 | 功能描述 | 转移条件 | 下一状态 |
|------|------|---------|---------|---------|
| W_IDLE | 2'b00 | 空闲，可接受 AW。S_AWREADY=M_AWREADY | AW 握手（S_AWVALID && S_AWREADY） | W_ACTIVE |
| W_ACTIVE | 2'b01 | 写数据流。源握手拍锁存目标拍到 w_out 输出流水（含 w_prev 采样、w_first_done 更新） | 源 WLAST 握手 && off>0 | W_TAIL |
| | | | 源 WLAST 握手 && off==0 | W_DONE |
| W_TAIL | 2'b10 | 目标拍 N-1 交付完成后锁存尾拍输出（数据=w_prev 高 off 字节，WLAST=1） | w_out_valid && M_WREADY && w_out_last（尾拍交付完成） | W_DONE |
| W_DONE | 2'b11 | 等待 B。目标末拍仍经输出流水交付 | B 握手（M_BVALID && S_BREADY） | W_IDLE |

### 读通道（r_state）
| 状态 | 编码 | 功能描述 | 转移条件 | 下一状态 |
|------|------|---------|---------|---------|
| R_IDLE | 1'b0 | 空闲，可接受 AR。S_ARREADY=M_ARREADY | AR 握手（S_ARVALID && S_ARREADY） | R_ACTIVE |
| R_ACTIVE | 1'b1 | 读数据流。目标拍握手 → r_beat++、r_prev 采样；RVALID_src 按 off/r_beat 组合 | 目标 RLAST 握手（M_RVALID && M_RLAST && RREADY_dst） | R_IDLE |

## 边界情况与错误处理

| 边界场景 | 处理 |
|---------|------|
| off=0（对齐） | 全部直通：地址不变（低 LOG_W 位已为 0）、无尾拍（ALEN 不加）、W/R 数据直通（移位量为 0 时公式退化：dst = src | (prev>>W*8)= src ✓） |
| 源单拍非对齐（ALEN=0） | 目标 2 拍：拍 0 = 源数据高 (W-off) 字节 + 填充，尾拍 = 高 off 字节 |
| 目标侧背压（M_WREADY=0） | WREADY_src=0，源侧冻结，valid 保持，数据不丢不重 ✓ |
| 源侧背压（S_WREADY=0） | 目标侧 WVALID_dst 保持（直通），等待源数据 ✓ |
| 读目标拍 0 背压 | RREADY_dst 传导 S_RREADY，拍 0 保持直到握手才缓冲 ✓ |
| 复位在事务中途 | 全部状态复位 IDLE、缓冲清零；M 侧 valid 全部拉低，无残存事务（丢弃在途事务，TB 不复位验证该场景） |
| ALEN=255 且非对齐 | 长度 +1 溢出，不支持（记录局限） |
| FIXED/WRAP 突发 | 不检测，地址/长度转换语义不正确，不支持（TB 保证仅 INCR） |
| 源 WSTRB 非法（中间拍非全 1） | 不校验，透传重排（TB 保证合法激励） |

## 时序波形（关键场景 ASCII）

### 场景 1：对齐突发 off=0（直通，零开销）
```
AWVALID_s ─┐──┐        WVALID_s/WVALID_d ─┐─┐─┐─┐
          └──┘          WLAST_s/WLAST_d ──┐       (同拍，直通)
WREADY_s=WREADY_d      └───────────┘
```

### 场景 2：非对齐写 + 目标背压（off=3）
```
clk       ┬──┬──┬──┬──┬──┬──┬──┬──┬──
WVALID_s  ─┐  ┐  ┐  ┐              (源拍0..3，WLAST 在拍3)
          └──┘  └──┘  └──┘  └──
WREADY_s  ────┐  ┌────┐  ┌───       (目标背压传导)
              └──┘    └──┘   └─
WVALID_d  ─┐  ┐  ┌────┐  ┐  ┌─      (尾拍多 1 拍)
          └──┘  └──┘    └──┘  └─
WLAST_d   ───────────────────┐_
                            └─
```

### 场景 3：非对齐读（off=3，输出延迟 1 拍）
```
M_RVALID  ─┐──┐──┐──┐──┐──          (目标拍 0..4，RLAST 在拍 4)
          └──┘──┘──┘──┘──┘
S_RVALID  ──────┐──┐──┐──┐──         (延迟 1 拍，拍 0 不输出)
                └──┘──┘──┘──┘
S_RLAST   ─────────────────┐─         (随目标 RLAST 拍)
                           └
```

## 资源预估（W=8，64 位）

| 资源 | 估算 | 依据 |
|------|------|------|
| 触发器 | ~170 | w_prev 64 + w_prev_strb 8 + w_out 数据/STRB/USER/last/valid 74 + r_prev 64 + r_prev_user 1 + 状态/偏移/标志 ~14 |
| LUT | ~120 | 2×（8 字节桶形移位 + WSTRB 移位 + 控制译码） |
| BRAM | 0 | 全寄存器实现 |

## 模块内部流程（编码锚点，与代码 `// ---- N. ----` 注释一一对应）

1. 端口声明（S_AXI + M_AXI 全通道 + clk/rst_n）
2. M_AXI 主接口端口（与 S 侧镜像）
3. localparam（W、LOG_W、STRB_W）
4. 写通道状态机（FSM 定义、握手信号、状态转移、aw_off 采样、w_prev 缓冲）
5. 写通道 AW：接受条件、对齐地址、长度+1、透传
6. 写通道 W：数据/WSTRB 字节重排、尾拍、WVALID/WLAST 译码
7. 写通道 B：透传 + 完成判定
8. 读通道状态机（FSM 定义、握手信号、状态转移、ar_off/r_first_done 采样、r_prev 缓冲）
9. 读通道 AR：接受条件、对齐地址、长度+1、透传
10. 读通道 R：数据字节重排、RVALID/RLAST 映射
