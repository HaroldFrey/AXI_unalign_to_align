// ============================================================================
// Module    : axi_unalign_to_align
// Function  : AXI4 非对齐 INCR 突发 -> 对齐地址 + 对齐字节流转换器
//             从 S_AXI 接收非对齐 INCR 传输，转换为对齐事务经 M_AXI 发出
//             对齐传输（off=0）直通零开销；非对齐传输目标 ALEN = 源 ALEN + 1
// Design    : doc/rtl/设计方案_axi_unalign_to_align.md
// Language  : SystemVerilog (IEEE 1800-2017)，可综合
// ============================================================================
module axi_unalign_to_align #(
  parameter int DATA_WIDTH = 64,       // 数据总线位宽，8 的倍数
  parameter int ADDR_WIDTH = 32,       // 地址位宽
  parameter int ID_WIDTH   = 4,        // AXI ID 位宽
  parameter int USER_WIDTH = 1         // USER 信号位宽（透传，不使用其功能）
) (
  input  logic                      clk,
  input  logic                      rst_n,
  // ---- 1. S_AXI 从接口（主机侧） ----
  // 写地址通道
  input  logic [ID_WIDTH-1:0]       s_awid,
  input  logic [ADDR_WIDTH-1:0]     s_awaddr,
  input  logic [7:0]                s_awlen,
  input  logic [2:0]                s_awsize,
  input  logic [1:0]                s_awburst,
  input  logic [3:0]                s_awcache,
  input  logic [2:0]                s_awprot,
  input  logic [3:0]                s_awqos,
  input  logic [USER_WIDTH-1:0]     s_awuser,
  input  logic                      s_awvalid,
  output logic                      s_awready,
  // 写数据通道
  input  logic [DATA_WIDTH-1:0]     s_wdata,
  input  logic [DATA_WIDTH/8-1:0]   s_wstrb,
  input  logic [USER_WIDTH-1:0]     s_wuser,
  input  logic                      s_wlast,
  input  logic                      s_wvalid,
  output logic                      s_wready,
  // 写响应通道
  output logic [ID_WIDTH-1:0]       s_bid,
  output logic [1:0]                s_bresp,
  output logic [USER_WIDTH-1:0]     s_buser,
  output logic                      s_bvalid,
  input  logic                      s_bready,
  // 读地址通道
  input  logic [ID_WIDTH-1:0]       s_arid,
  input  logic [ADDR_WIDTH-1:0]     s_araddr,
  input  logic [7:0]                s_arlen,
  input  logic [2:0]                s_arsize,
  input  logic [1:0]                s_arburst,
  input  logic [3:0]                s_arcache,
  input  logic [2:0]                s_arprot,
  input  logic [3:0]                s_arqos,
  input  logic [USER_WIDTH-1:0]     s_aruser,
  input  logic                      s_arvalid,
  output logic                      s_arready,
  // 读数据通道
  output logic [ID_WIDTH-1:0]       s_rid,
  output logic [DATA_WIDTH-1:0]     s_rdata,
  output logic [1:0]                s_rresp,
  output logic [USER_WIDTH-1:0]     s_ruser,
  output logic                      s_rlast,
  output logic                      s_rvalid,
  input  logic                      s_rready,
  // ---- 2. M_AXI 主接口（下游侧，与 S 侧镜像） ----
  // 写地址通道
  output logic [ID_WIDTH-1:0]       m_awid,
  output logic [ADDR_WIDTH-1:0]     m_awaddr,
  output logic [7:0]                m_awlen,
  output logic [2:0]                m_awsize,
  output logic [1:0]                m_awburst,
  output logic [3:0]                m_awcache,
  output logic [2:0]                m_awprot,
  output logic [3:0]                m_awqos,
  output logic [USER_WIDTH-1:0]     m_awuser,
  output logic                      m_awvalid,
  input  logic                      m_awready,
  // 写数据通道
  output logic [DATA_WIDTH-1:0]     m_wdata,
  output logic [DATA_WIDTH/8-1:0]   m_wstrb,
  output logic [USER_WIDTH-1:0]     m_wuser,
  output logic                      m_wlast,
  output logic                      m_wvalid,
  input  logic                      m_wready,
  // 写响应通道
  input  logic [ID_WIDTH-1:0]       m_bid,
  input  logic [1:0]                m_bresp,
  input  logic [USER_WIDTH-1:0]     m_buser,
  input  logic                      m_bvalid,
  output logic                      m_bready,
  // 读地址通道
  output logic [ID_WIDTH-1:0]       m_arid,
  output logic [ADDR_WIDTH-1:0]     m_araddr,
  output logic [7:0]                m_arlen,
  output logic [2:0]                m_arsize,
  output logic [1:0]                m_arburst,
  output logic [3:0]                m_arcache,
  output logic [2:0]                m_arprot,
  output logic [3:0]                m_arqos,
  output logic [USER_WIDTH-1:0]     m_aruser,
  output logic                      m_arvalid,
  input  logic                      m_arready,
  // 读数据通道
  input  logic [ID_WIDTH-1:0]       m_rid,
  input  logic [DATA_WIDTH-1:0]     m_rdata,
  input  logic [1:0]                m_rresp,
  input  logic [USER_WIDTH-1:0]     m_ruser,
  input  logic                      m_rlast,
  input  logic                      m_rvalid,
  output logic                      m_rready
);

  // ---- 3. localparam ----
  localparam int W     = DATA_WIDTH / 8;      // 数据总线字节数
  localparam int LOG_W = $clog2(W);           // 字节寻址低 log2W 位
  localparam int STRB_W = W;                  // WSTRB 位宽

  // ---- 4. 写通道状态机 ----
  typedef enum logic [1:0] {
    W_IDLE   = 2'b00,   // 空闲，可接受 AW
    W_ACTIVE = 2'b01,   // 写数据流（源拍与目标拍一一对应握手）
    W_TAIL   = 2'b10,   // 尾拍输出（非对齐时源完成后多 1 拍）
    W_DONE   = 2'b11    // 等待 B 响应
  } w_state_t;
  w_state_t w_state, w_state_next;


  // 写通道握手信号
  logic aw_handshake, w_handshake, b_handshake;
  assign aw_handshake = s_awvalid && s_awready;
  assign w_handshake  = s_wvalid  && s_wready;
  assign b_handshake  = m_bvalid  && m_bready;                // 仅在 W_DONE 接受 B

  // 状态转移
  always_comb begin
    w_state_next = w_state;
    case (w_state)
      W_IDLE:   if (aw_handshake)                 w_state_next = W_ACTIVE;
      W_ACTIVE: if (w_handshake && s_wlast) begin
                   if (aw_off != '0) w_state_next = W_TAIL;   // 非对齐：源完成后需尾拍
                   else              w_state_next = W_DONE;   // 对齐：无尾拍
                 end
      W_TAIL:   if (w_out_valid && m_wready && w_out_last) w_state_next = W_DONE;  // 尾拍完成
      W_DONE:   if (b_handshake)                  w_state_next = W_IDLE;
      default:  w_state_next = W_IDLE;
    endcase
  end

  // ---- 5. 写通道 AW：地址对齐 + 长度 +1 + 透传 ----
  assign s_awready = m_awready && (w_state == W_IDLE);          // 空闲才接受
  assign m_awvalid = s_awvalid && (w_state == W_IDLE);          // 空闲才发出
  assign m_awaddr  = {s_awaddr[ADDR_WIDTH-1:LOG_W], {LOG_W{1'b0}}};  // floor 对齐
  assign m_awlen   = s_awlen + (|s_awaddr[LOG_W-1:0] ? 8'd1 : 8'd0); // 非对齐 +1 拍
  assign m_awid    = s_awid;
  assign m_awsize  = s_awsize;
  assign m_awburst = s_awburst;
  assign m_awcache = s_awcache;
  assign m_awprot  = s_awprot;
  assign m_awqos   = s_awqos;
  assign m_awuser  = s_awuser;

  // ---- 6. 写通道 W：数据/WSTRB 字节重排 + 输出流水 + 尾拍 ----
  // 目标拍 = {源上一拍（w_prev）高 off 字节放低位置} | {源当前拍低 (W-off) 字节放高位置}
  //   wdata_dst = (s_wdata << off*8) | (w_prev >> (W-off)*8)
  //   wstrb_dst = (s_wstrb << off)   | (w_prev_strb >> (W-off))
  // 目标首拍（w_first_done=0）低 off 字节/位强制为 0（对应源地址之前的填充区）
  // off=0 时公式退化为 s_wdata / s_wstrb（直通）
  // 注：移位量用 *8 而非 <<3——aw_off 位宽仅 LOG_W 位，<<3 会被截断为 0
  // 实现要点：缓冲采样（w_prev）+ 组合计算 + 输出锁存合并于同一 always_ff——
  // 进程内所有非阻塞 RHS 在 NBA 前求值（标准语义，任何仿真器保证），
  // 规避 iverilog 跨进程调度不可预测导致的同拍竞态
  logic [LOG_W-1:0] aw_off;                     // 当前写事务首拍偏移（AW 握手采样）
  logic             w_first_done;               // 源首拍已握手（首拍前 w_prev 视为 0）
  logic [DATA_WIDTH-1:0] w_prev;                // 源上一拍数据缓冲
  logic [STRB_W-1:0]     w_prev_strb;           // 源上一拍 WSTRB 缓冲
  logic             w_out_valid, w_out_last;
  logic [DATA_WIDTH-1:0] w_out_data;
  logic [STRB_W-1:0]     w_out_strb;
  logic [USER_WIDTH-1:0] w_out_user;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      w_out_valid  <= 1'b0;
      w_out_last   <= 1'b0;
      w_out_data   <= '0;
      w_out_strb   <= '0;
      w_out_user   <= '0;
      w_prev       <= '0;
      w_prev_strb  <= '0;
      w_first_done <= 1'b0;
    end else begin
      // 事务首拍标志（与锁存同进程：RHS 读到的是本拍旧值）
      if (aw_handshake)      w_first_done <= 1'b0;   // 新事务：目标首拍尚未输出
      else if (w_handshake)  w_first_done <= 1'b1;   // 源首拍已握手
      // 锁存 / 交付
      if (w_handshake) begin
        // 源拍 i 握手：锁存目标拍 i（RHS 用 w_prev 本拍旧值 = 源拍 i-1）
        w_out_valid <= 1'b1;
        w_out_data  <= (s_wdata << (aw_off * 8)) |
                       ((w_first_done ? w_prev : '0) >> ((W - aw_off) * 8));
        w_out_strb  <= (s_wstrb << aw_off) |
                       ((w_first_done ? w_prev_strb : '0) >> (W - aw_off));
        w_out_user  <= s_wuser;
        w_out_last  <= (aw_off == '0) ? s_wlast : 1'b0;  // 非对齐时目标 WLAST 在尾拍
        // 源拍缓冲（同进程内 RHS 已求值，无竞态）
        w_prev      <= s_wdata;
        w_prev_strb <= s_wstrb;
      end else if ((w_state == W_TAIL) && !w_out_valid) begin
        // 目标拍 N-1 已交付，锁存尾拍（W_TAIL 无握手，w_prev = 源末拍稳定）
        w_out_valid <= 1'b1;
        w_out_data  <= w_prev >> ((W - aw_off) * 8);   // 源末拍高 off 字节放低位
        w_out_strb  <= w_prev_strb >> (W - aw_off);
        w_out_user  <= '0;
        w_out_last  <= 1'b1;
      end else if (w_out_valid && m_wready) begin
        // 目标拍交付完成
        w_out_valid <= 1'b0;
      end
    end
  end

  // ---- 状态寄存器（aw_off 采样与状态转移；锁存块读 aw_off 时为跨拍稳定值）----
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      w_state <= W_IDLE;
      aw_off  <= '0;
    end else begin
      w_state <= w_state_next;
      if (aw_handshake) aw_off <= s_awaddr[LOG_W-1:0];  // 采样当前事务偏移
    end
  end

  // 源侧背压：输出流水未完成时暂停源拍（目标侧 ready 反压）
  assign s_wready = (w_state == W_ACTIVE) && (w_out_valid ? m_wready : 1'b1);

  assign m_wvalid = w_out_valid;
  assign m_wdata  = w_out_data;
  assign m_wstrb  = w_out_strb;
  assign m_wuser  = w_out_user;
  assign m_wlast  = w_out_last;

  // ---- 7. 写通道 B：透传 + 完成判定 ----
  // B 仅在 W_DONE 状态接受（防止 B 早于状态机到达导致 W_DONE 死锁）
  assign s_bvalid = m_bvalid;
  assign s_bid    = m_bid;
  assign s_bresp  = m_bresp;
  assign s_buser  = m_buser;
  assign m_bready = (w_state == W_DONE) ? s_bready : 1'b0;

  // ---- 8. 读通道状态机 ----
  typedef enum logic {
    R_IDLE   = 1'b0,   // 空闲，可接受 AR
    R_ACTIVE = 1'b1    // 读数据流
  } r_state_t;
  r_state_t r_state, r_state_next;

  logic [LOG_W-1:0] ar_off;                     // 当前读事务首拍偏移（AR 握手采样）
  logic             r_first_done;               // 目标首拍已握手（非对齐时不输出该拍）
  logic [DATA_WIDTH-1:0] r_prev;                // 目标上一拍数据缓冲
  logic [USER_WIDTH-1:0] r_prev_user;           // 目标上一拍 RUSER 缓冲

  // 读通道握手信号
  logic ar_handshake, r_beat_handshake;
  assign ar_handshake    = s_arvalid && s_arready;
  assign r_beat_handshake = m_rvalid && m_rready;   // 目标拍握手

  // 状态转移
  always_comb begin
    r_state_next = r_state;
    case (r_state)
      R_IDLE:   if (ar_handshake)                       r_state_next = R_ACTIVE;
      R_ACTIVE: if (r_beat_handshake && m_rlast)        r_state_next = R_IDLE;
      default:  r_state_next = R_IDLE;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      r_state      <= R_IDLE;
      ar_off       <= '0;
      r_first_done <= 1'b0;
    end else begin
      r_state <= r_state_next;
      if (ar_handshake) begin
        ar_off       <= s_araddr[LOG_W-1:0];   // 采样当前事务偏移
        r_first_done <= 1'b0;                  // 新事务：目标首拍未到
      end else if (r_beat_handshake) begin
        r_first_done <= 1'b1;                  // 目标首拍已握手
      end
    end
  end

  // 目标拍缓冲（每拍握手更新，供源侧下一拍拼接）
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      r_prev      <= '0;
      r_prev_user <= '0;
    end else if (r_beat_handshake) begin
      r_prev      <= m_rdata;
      r_prev_user <= m_ruser;
    end
  end

  // ---- 9. 读通道 AR：地址对齐 + 长度 +1 + 透传 ----
  assign s_arready = m_arready && (r_state == R_IDLE);
  assign m_arvalid = s_arvalid && (r_state == R_IDLE);
  assign m_araddr  = {s_araddr[ADDR_WIDTH-1:LOG_W], {LOG_W{1'b0}}};
  assign m_arlen   = s_arlen + (|s_araddr[LOG_W-1:0] ? 8'd1 : 8'd0);
  assign m_arid    = s_arid;
  assign m_arsize  = s_arsize;
  assign m_arburst = s_arburst;
  assign m_arcache = s_arcache;
  assign m_arprot  = s_arprot;
  assign m_arqos   = s_arqos;
  assign m_aruser  = s_aruser;

  // ---- 10. 读通道 R：数据字节重排（延迟 1 拍）+ RVALID/RLAST 映射 ----
  // 目标拍 i 握手时输出源拍 i-1（r_prev = 目标拍 i-1）：
  //   源拍 = {目标上一拍字节[off..W-1] 放低位} | {目标当前拍字节[0..off-1] 放高位}
  //   rdata_src = (r_prev >> off*8) | (m_rdata << (W-off)*8)
  // off=0 时直通（注：移位量用 *8，见写通道注释）
  logic [DATA_WIDTH-1:0] rdata_comb;
  assign rdata_comb = (r_prev  >> (ar_off * 8)) | (m_rdata << ((W - ar_off) * 8));

  assign m_rready = (r_state == R_ACTIVE) ? s_rready : 1'b0;  // 源侧背压传导
  assign s_rvalid = (r_state == R_ACTIVE) && m_rvalid &&
                    ((ar_off == '0) || r_first_done);   // 目标首拍只缓冲不输出
  assign s_rlast  = (r_state == R_ACTIVE) && m_rlast &&
                    ((ar_off == '0) || r_first_done);
  assign s_rdata  = (ar_off == '0) ? m_rdata : rdata_comb;
  assign s_rid    = m_rid;
  assign s_rresp  = m_rresp;
  assign s_ruser  = (ar_off == '0) ? m_ruser : r_prev_user;

endmodule
