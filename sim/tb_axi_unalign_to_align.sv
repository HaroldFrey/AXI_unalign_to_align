// ============================================================================
// Testbench : tb_axi_unalign_to_align
// Function  : axi_unalign_to_align 基本功能验证（简单语法，iverilog 兼容）
//             主机模型 task 驱动 S_AXI，从设备模型响应 M_AXI 并写入内存，
//             逐字节比对数据，输出 ALL PASS / FAIL
// Scenarios : 对齐写/读直通、非对齐写/读（off=1/2/3/5/7）、连续混合事务、
//             写/读背压、ID/USER 透传
// ============================================================================
`timescale 1ns/1ps

module tb_axi_unalign_to_align;

  // ---------------- 1. 参数 ----------------
  localparam int DATA_WIDTH = 64;
  localparam int ADDR_WIDTH = 32;
  localparam int ID_WIDTH   = 4;
  localparam int USER_WIDTH = 1;
  localparam int W     = DATA_WIDTH / 8;   // 字节数
  localparam int LOG_W = $clog2(W);

  // ---------------- 2. 时钟 / 复位 ----------------
  reg clk = 0;
  always #5 clk = ~clk;
  reg rst_n;

  // ---------------- 3. S_AXI 主机侧驱动 ----------------
  reg  [ID_WIDTH-1:0]   s_awid, s_arid;
  reg  [ADDR_WIDTH-1:0] s_awaddr, s_araddr;
  reg  [7:0]            s_awlen, s_arlen;
  reg  [2:0]            s_awsize, s_arsize;
  reg  [1:0]            s_awburst, s_arburst;
  reg  [3:0]            s_awcache, s_arcache;
  reg  [2:0]            s_awprot, s_arprot;
  reg  [3:0]            s_awqos, s_arqos;
  reg  [USER_WIDTH-1:0] s_awuser, s_aruser, s_wuser;
  reg                   s_awvalid, s_arvalid, s_wvalid, s_wlast;
  reg                   s_bready, s_rready;
  reg  [DATA_WIDTH-1:0] s_wdata;
  reg  [W-1:0]          s_wstrb;
  wire                  s_awready, s_wready, s_bvalid, s_arready;
  wire                  s_rvalid, s_rlast;
  wire [ID_WIDTH-1:0]   s_bid, s_rid;
  wire [1:0]            s_bresp, s_rresp;
  wire [DATA_WIDTH-1:0] s_rdata;
  wire [USER_WIDTH-1:0] s_buser, s_ruser;

  // ---------------- 4. M_AXI 下游从设备侧 ----------------
  wire [ID_WIDTH-1:0]   m_awid, m_arid;
  wire [ADDR_WIDTH-1:0] m_awaddr, m_araddr;
  wire [7:0]            m_awlen, m_arlen;
  wire [2:0]            m_awsize, m_arsize;
  wire [1:0]            m_awburst, m_arburst;
  wire [3:0]            m_awcache, m_arcache;
  wire [2:0]            m_awprot, m_arprot;
  wire [3:0]            m_awqos, m_arqos;
  wire [USER_WIDTH-1:0] m_awuser, m_aruser, m_wuser, m_buser, m_ruser;
  wire [ID_WIDTH-1:0]   m_bid, m_rid;
  wire [1:0]            m_bresp, m_rresp;
  wire                  m_awvalid, m_wvalid, m_wlast, m_bvalid;
  wire                  m_arvalid, m_rvalid, m_rlast;
  wire [DATA_WIDTH-1:0] m_wdata;
  logic [DATA_WIDTH-1:0] m_rdata;           // 从设备输出，由 always_comb 驱动
  wire [W-1:0]          m_wstrb;
  reg                   m_awready, m_wready, m_arready, m_bready, m_rready;

  // ---------------- 5. DUT 实例化 ----------------
  axi_unalign_to_align #(
    .DATA_WIDTH(DATA_WIDTH),
    .ADDR_WIDTH(ADDR_WIDTH),
    .ID_WIDTH  (ID_WIDTH),
    .USER_WIDTH(USER_WIDTH)
  ) dut (
    .clk      (clk),      .rst_n    (rst_n),
    .s_awid   (s_awid),   .s_awaddr (s_awaddr), .s_awlen (s_awlen),
    .s_awsize (s_awsize), .s_awburst(s_awburst), .s_awcache(s_awcache),
    .s_awprot (s_awprot), .s_awqos  (s_awqos),   .s_awuser (s_awuser),
    .s_awvalid(s_awvalid),.s_awready(s_awready),
    .s_wdata  (s_wdata),  .s_wstrb  (s_wstrb),   .s_wuser (s_wuser),
    .s_wlast  (s_wlast),  .s_wvalid (s_wvalid),  .s_wready(s_wready),
    .s_bid    (s_bid),    .s_bresp  (s_bresp),   .s_buser (s_buser),
    .s_bvalid (s_bvalid), .s_bready (s_bready),
    .s_arid   (s_arid),   .s_araddr (s_araddr),  .s_arlen (s_arlen),
    .s_arsize (s_arsize), .s_arburst(s_arburst), .s_arcache(s_arcache),
    .s_arprot (s_arprot), .s_arqos  (s_arqos),   .s_aruser (s_aruser),
    .s_arvalid(s_arvalid),.s_arready(s_arready),
    .s_rid    (s_rid),    .s_rdata  (s_rdata),   .s_rresp (s_rresp),
    .s_ruser  (s_ruser),  .s_rlast  (s_rlast),   .s_rvalid(s_rvalid),
    .s_rready (s_rready),
    .m_awid   (m_awid),   .m_awaddr (m_awaddr),  .m_awlen (m_awlen),
    .m_awsize (m_awsize), .m_awburst(m_awburst), .m_awcache(m_awcache),
    .m_awprot (m_awprot), .m_awqos  (m_awqos),   .m_awuser (m_awuser),
    .m_awvalid(m_awvalid),.m_awready(m_awready),
    .m_wdata  (m_wdata),  .m_wstrb  (m_wstrb),   .m_wuser (m_wuser),
    .m_wlast  (m_wlast),  .m_wvalid (m_wvalid),  .m_wready(m_wready),
    .m_bid    (m_bid),    .m_bresp  (m_bresp),   .m_buser (m_buser),
    .m_bvalid (m_bvalid), .m_bready (m_bready),
    .m_arid   (m_arid),   .m_araddr (m_araddr),  .m_arlen (m_arlen),
    .m_arsize (m_arsize), .m_arburst(m_arburst), .m_arcache(m_arcache),
    .m_arprot (m_arprot), .m_arqos  (m_arqos),   .m_aruser (m_aruser),
    .m_arvalid(m_arvalid),.m_arready(m_arready),
    .m_rid    (m_rid),    .m_rdata  (m_rdata),   .m_rresp (m_rresp),
    .m_ruser  (m_ruser),  .m_rlast  (m_rlast),   .m_rvalid(m_rvalid),
    .m_rready (m_rready)
  );

  // ---------------- 6. 从设备内存模型 ----------------
  reg [7:0] mem [0:1023];          // 从设备侧存储（地址 < 1024 直接索引）

  // 从设备写侧状态
  reg [ADDR_WIDTH-1:0] d_awaddr;
  reg [ID_WIDTH-1:0]   d_awid;
  reg [USER_WIDTH-1:0] d_awuser;
  reg                  d_wact;     // 写事务进行中
  reg                  d_bpend;    // 等待 B 交付
  // 从设备读侧状态
  reg [ADDR_WIDTH-1:0] d_araddr;
  reg [7:0]            d_arlen, d_rcnt;
  reg [ID_WIDTH-1:0]   d_arid;
  reg [USER_WIDTH-1:0] d_aruser;
  reg                  d_ract;     // 读事务进行中

  // ---------------- 7. 从设备：AW 捕获 + W 写入 + B 返回 ----------------
  // 用 initial + forever（而非 always_ff）：iverilog 中 initial 进程的 posedge
  // 唤醒先于 DUT 的 always_ff NBA 更新，采样 DUT 输出无同拍竞态（与 read_txn 一致）
  initial begin
    d_wact  = 1'b0;
    d_bpend = 1'b0;
    d_awaddr = '0;
    d_awid   = '0;
    d_awuser = '0;
    forever begin
      @(posedge clk);
      // AW 捕获 + 地址对齐断言
      if (m_awvalid && m_awready) begin
        if (m_awaddr[LOG_W-1:0] !== '0) begin
          err_cnt = err_cnt + 1;
          $display("FAIL: M_AWADDR 未对齐 %h", m_awaddr);
        end
        d_awaddr <= m_awaddr;
        d_awid   <= m_awid;
        d_awuser <= m_awuser;
        d_wact   <= 1'b1;
      end
      // W 数据写入（局部循环变量，避免多进程共享变量竞争）
      if (d_wact && m_wvalid && m_wready) begin
        for (int k = 0; k < W; k = k + 1) begin
          if (m_wstrb[k])
            mem[d_awaddr + k] <= m_wdata[k*8 +: 8];
        end
        d_awaddr <= d_awaddr + W;   // 突发地址步进
        if (m_wlast) begin
          d_wact  <= 1'b0;
          d_bpend <= 1'b1;
        end
      end
      // B 响应（回显 AWID/AWUSER）
      if (d_bpend && m_bready) d_bpend <= 1'b0;
    end
  end

  assign m_awready = 1'b1;                          // 无背压
  assign m_bvalid  = d_bpend;
  assign m_bid     = d_awid;
  assign m_bresp   = 2'b00;                         // OKAY
  assign m_buser   = d_awuser;

  // ---------------- 8. 从设备：AR 捕获 + R 返回 ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      d_ract   <= 1'b0;
      d_rcnt   <= '0;
      d_araddr <= '0;
      d_arlen  <= '0;
      d_arid   <= '0;
      d_aruser <= '0;
    end else begin
      if (m_arvalid && m_arready) begin
        if (m_araddr[LOG_W-1:0] !== '0) begin
          err_cnt = err_cnt + 1;
          $display("FAIL: M_ARADDR 未对齐 %h", m_araddr);
        end
        d_araddr <= m_araddr;
        d_arlen  <= m_arlen;
        d_arid   <= m_arid;
        d_aruser <= m_aruser;
        d_ract   <= 1'b1;
        d_rcnt   <= '0;
      end
      // R 拍推进（握手才计数）
      if (d_ract && m_rvalid && m_rready) begin
        d_rcnt <= d_rcnt + 1'b1;
        if (m_rlast) d_ract <= 1'b0;
      end
    end
  end

  always_comb begin
    m_rdata = '0;
    for (int k = 0; k < W; k = k + 1)
      m_rdata[k*8 +: 8] = mem[d_araddr + d_rcnt*W + k];
  end

  assign m_arready = 1'b1;
  assign m_rvalid  = d_ract && !(bp_r_ena && (bp_cnt % 4 == 0));  // 背压模式周期性拉低
  assign m_rlast   = (d_rcnt == d_arlen);
  assign m_rid     = d_arid;
  assign m_rresp   = 2'b00;
  assign m_ruser   = d_aruser;

  // ---------------- 9. 背压控制 ----------------
  integer bp_cnt;
  reg bp_w_ena, bp_r_ena;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) bp_cnt <= 0;
    else        bp_cnt <= bp_cnt + 1;
  end
  assign m_wready = bp_w_ena ? (bp_cnt % 4 != 0) : 1'b1;   // 每 4 拍拉低 1 拍

  // ---------------- 10. 错误计数与自检 ----------------
  integer err_cnt;

  // ---------------- 11. 写事务 task（主机模型） ----------------
  task write_txn(input [ADDR_WIDTH-1:0] addr, input [7:0] len,
                 input [ID_WIDTH-1:0] tid);
    integer i;
    reg [7:0] off;
    reg [W-1:0] strb_first;
    begin
      // AW 阶段：地址/长度/属性驱动 + 握手
      s_awaddr  = addr;
      s_awlen   = len;
      s_awid    = tid;
      s_awsize  = 3'b011;          // 8 字节
      s_awburst = 2'b01;           // INCR
      s_awcache = 4'b0011;
      s_awprot  = 3'b010;
      s_awqos   = 4'h0;
      s_awuser  = {USER_WIDTH{1'b1}};
      s_awvalid = 1'b1;
      @(posedge clk);
      while (!s_awready) @(posedge clk);
      #1;   // 握手拍完成后再修改信号（iverilog 中 initial 先于 DUT 采样，需错开）
      // 握手拍断言：目标地址对齐、长度 +1、ID 透传
      off = addr[LOG_W-1:0];
      if (m_awaddr[LOG_W-1:0] !== '0) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: M_AWADDR 未对齐 %h", m_awaddr);
      end
      if (m_awlen !== (len + (off ? 1'b1 : 1'b0))) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: M_AWLEN=%0d 期望 %0d (off=%0d)", m_awlen, len + (off ? 1 : 0), off);
      end
      if (m_awid !== tid) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: M_AWID=%h 期望 %h", m_awid, tid);
      end
      s_awvalid = 1'b0;

      // W 阶段：逐拍数据（每字节 = 源字节地址 & 0xFF）+ 握手
      // 源首拍 WSTRB 全 1：非对齐 INCR 首拍的 W 字节均在传输范围内
      for (i = 0; i <= len; i = i + 1) begin
        #1;   // 数据修改与 DUT 采样错开（iverilog 时序）
        for (int k = 0; k < W; k = k + 1)
          s_wdata[k*8 +: 8] = (addr + i*W + k) & 8'hFF;
        s_wstrb = {W{1'b1}};
        s_wuser = {USER_WIDTH{1'b1}};
        s_wlast = (i == len);
        s_wvalid = 1'b1;
        @(posedge clk);
        while (!s_wready) @(posedge clk);
        #1;   // 握手拍完成后再修改下一拍数据
      end
      s_wvalid = 1'b0;

      // B 阶段：等待响应 + 透传断言
      s_bready = 1'b1;
      @(posedge clk);
      while (!s_bvalid) @(posedge clk);
      if (s_bid !== tid) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: S_BID=%h 期望 %h", s_bid, tid);
      end
      if (s_bresp !== 2'b00) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: S_BRESP=%b", s_bresp);
      end
      if (s_buser !== {USER_WIDTH{1'b1}}) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: S_BUSER 透传错误");
      end
      s_bready = 1'b0;
    end
  endtask

  // ---------------- 12. 读事务 task（主机模型） ----------------
  task read_txn(input [ADDR_WIDTH-1:0] addr, input [7:0] len,
                input [ID_WIDTH-1:0] tid);
    integer i;
    reg [7:0] off;
    begin
      // AR 阶段
      s_araddr  = addr;
      s_arlen   = len;
      s_arid    = tid;
      s_arsize  = 3'b011;
      s_arburst = 2'b01;
      s_arcache = 4'b0011;
      s_arprot  = 3'b010;
      s_arqos   = 4'h0;
      s_aruser  = {USER_WIDTH{1'b1}};
      s_arvalid = 1'b1;
      @(posedge clk);
      while (!s_arready) @(posedge clk);
      #1;   // 握手拍完成后再修改信号
      // 握手拍断言
      off = addr[LOG_W-1:0];
      if (m_araddr[LOG_W-1:0] !== '0) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: M_ARADDR 未对齐 %h", m_araddr);
      end
      if (m_arlen !== (len + (off ? 1'b1 : 1'b0))) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: M_ARLEN=%0d 期望 %0d (off=%0d)", m_arlen, len + (off ? 1 : 0), off);
      end
      if (m_arid !== tid) begin
        err_cnt = err_cnt + 1;
        $display("FAIL: M_ARID=%h 期望 %h", m_arid, tid);
      end
      s_arvalid = 1'b0;

      // R 阶段：接收 + 逐字节比对 mem + RLAST/RID/RUSER 断言
      s_rready = 1'b1;
      for (i = 0; i <= len; i = i + 1) begin
        @(posedge clk);
        while (!s_rvalid) @(posedge clk);
        for (int k = 0; k < W; k = k + 1) begin
          if (s_rdata[k*8 +: 8] !== mem[addr + i*W + k]) begin
            err_cnt = err_cnt + 1;
            $display("FAIL: R 拍%0d 字节%0d = %02h 期望 %02h",
                     i, k, s_rdata[k*8 +: 8], mem[addr + i*W + k]);
          end
        end
        if (s_rlast !== (i == len)) begin
          err_cnt = err_cnt + 1;
          $display("FAIL: RLAST 拍%0d = %b 期望 %b", i, s_rlast, (i == len));
        end
        if (s_rid !== tid) begin
          err_cnt = err_cnt + 1;
          $display("FAIL: S_RID=%h 期望 %h", s_rid, tid);
        end
        if (s_ruser !== {USER_WIDTH{1'b1}}) begin
          err_cnt = err_cnt + 1;
          $display("FAIL: S_RUSER 透传错误");
        end
      end
      s_rready = 1'b0;
    end
  endtask

  // ---------------- 13. 内存辅助 task ----------------
  // 预置读期望数据：mem[addr+j] = (addr+j) & 0xFF
  task preload_mem(input [ADDR_WIDTH-1:0] addr, input integer nbytes);
    integer k;
    begin
      for (k = 0; k < nbytes; k = k + 1)
        mem[addr + k] = (addr + k) & 8'hFF;
    end
  endtask

  // 校验写入结果：mem[addr+j] == (addr+j) & 0xFF
  task check_mem(input [ADDR_WIDTH-1:0] addr, input integer nbytes);
    integer k;
    integer bad;
    begin
      bad = 0;
      for (k = 0; k < nbytes; k = k + 1) begin
        if (mem[addr + k] !== ((addr + k) & 8'hFF)) begin   // 注意优先级：& 高于 !==
          bad = bad + 1;
          $display("FAIL: mem[%h] = %02h 期望 %02h", addr + k, mem[addr + k], (addr + k) & 8'hFF);
        end
      end
      if (bad) err_cnt = err_cnt + bad;
      else     $display("PASS: check_mem @%h n=%0d", addr, nbytes);
    end
  endtask

  // ---------------- 14. 测试主流程 ----------------
  initial begin
    // 初始化全部驱动信号
    rst_n = 1'b0;
    s_awvalid = 1'b0; s_arvalid = 1'b0; s_wvalid = 1'b0; s_wlast = 1'b0;
    s_bready  = 1'b0; s_rready  = 1'b0;
    s_awaddr = '0; s_araddr = '0; s_awlen = '0; s_arlen = '0;
    s_awid = '0; s_arid = '0; s_wdata = '0; s_wstrb = '0;
    s_awsize = '0; s_arsize = '0; s_awburst = '0; s_arburst = '0;
    s_awcache = '0; s_arcache = '0; s_awprot = '0; s_arprot = '0;
    s_awqos = '0; s_arqos = '0; s_awuser = '0; s_aruser = '0; s_wuser = '0;
    bp_w_ena = 1'b0; bp_r_ena = 1'b0;
    err_cnt = 0;
    for (int k = 0; k < 1024; k = k + 1) mem[k] = 8'h00;

    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    $display("== TC-1 对齐写（off=0 直通）==");
    write_txn(32'h020, 8'd0, 4'h1);       // len=0 单拍
    write_txn(32'h040, 8'd3, 4'h1);       // len=3 四拍
    check_mem(32'h020, 1);
    check_mem(32'h040, 32);

    $display("== TC-2 非对齐写 ==");
    write_txn(32'h021, 8'd0, 4'h2);       // off=1 len=0
    write_txn(32'h083, 8'd3, 4'h2);       // off=3 len=3
    write_txn(32'h0A5, 8'd3, 4'h3);       // off=5 len=3
    write_txn(32'h0C7, 8'd0, 4'h4);       // off=7 len=0
    check_mem(32'h021, 1);
    check_mem(32'h083, 32);
    check_mem(32'h0A5, 32);
    check_mem(32'h0C7, 1);

    $display("== TC-3 对齐读（off=0 直通）==");
    preload_mem(32'h100, 8);
    read_txn(32'h100, 8'd0, 4'h1);        // len=0
    preload_mem(32'h120, 32);
    read_txn(32'h120, 8'd3, 4'h1);        // len=3

    $display("== TC-4 非对齐读 ==");
    preload_mem(32'h142, 8);
    read_txn(32'h142, 8'd0, 4'h2);        // off=2 len=0
    preload_mem(32'h1C7, 32);
    read_txn(32'h1C7, 8'd3, 4'h3);        // off=7 len=3

    $display("== TC-5 连续混合事务（跨事务隔离）==");
    write_txn(32'h200, 8'd0, 4'h1);       // 对齐单拍
    read_txn(32'h200, 8'd0, 4'h1);        // 读回刚写入的数据
    write_txn(32'h205, 8'd3, 4'h2);       // off=5 len=3
    read_txn(32'h205, 8'd3, 4'h2);
    write_txn(32'h220, 8'd0, 4'h3);       // 对齐 len=0
    write_txn(32'h223, 8'd1, 4'h4);       // off=3 len=1
    read_txn(32'h223, 8'd1, 4'h4);
    write_txn(32'h240, 8'd3, 4'h5);       // 对齐 len=3
    read_txn(32'h240, 8'd3, 4'h5);
    write_txn(32'h247, 8'd0, 4'h6);       // off=7 单拍
    read_txn(32'h247, 8'd0, 4'h6);
    check_mem(32'h200, 1);
    check_mem(32'h205, 32);
    check_mem(32'h223, 16);
    check_mem(32'h240, 32);
    check_mem(32'h247, 1);

    $display("== TC-6 写背压（下游 WREADY 间歇拉低）==");
    bp_w_ena = 1'b1;
    write_txn(32'h300, 8'd3, 4'h1);       // 对齐 len=3
    write_txn(32'h305, 8'd3, 4'h2);       // off=5 len=3
    bp_w_ena = 1'b0;
    check_mem(32'h300, 32);
    check_mem(32'h305, 32);

    $display("== TC-7 读背压（下游 RVALID 间歇拉低）==");
    preload_mem(32'h340, 32);
    bp_r_ena = 1'b1;
    read_txn(32'h340, 8'd3, 4'h1);        // 对齐 len=3
    preload_mem(32'h347, 32);
    read_txn(32'h347, 8'd3, 4'h2);        // off=7 len=3
    bp_r_ena = 1'b0;

    // ---- 结果汇总 ----
    $display("");
    if (err_cnt == 0) begin
      $display("==============================================");
      $display("            *** ALL PASS ***");
      $display("==============================================");
    end else begin
      $display("==============================================");
      $display("            *** FAIL: %0d ERRORS ***", err_cnt);
      $display("==============================================");
    end
    $finish;
  end

  // ---------------- 15. VCD 波形 ----------------
  initial begin
    $dumpfile("tb_axi_unalign_to_align.vcd");
    $dumpvars(0, tb_axi_unalign_to_align);
  end

endmodule
