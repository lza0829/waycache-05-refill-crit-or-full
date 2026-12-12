`timescale 1ns/1ps
`include "waycache_defs.vh"

// 慢存突发回填返回策略专项激励（四档样本）：
//   样本一 行首字 off=0 缺失；样本二 行中字 off=2 缺失；
//   样本三 行末字 off=3 缺失；样本四 无缺失直接命中对照。
// 逐拍输出 REFILL_BEAT（回填进度+黄金主存对读）与 SAMPLE（半行成品判定），
// 同一份激励在 crit_first / line_done 两种编译策略下跑出截然相反的半行结论。
module tb_refill_policy;
    reg clk;
    reg rst_n;

    reg                  req_valid;
    wire                 req_ready;
    reg  [1:0]           req_op;
    reg  [`WC_ADDR_W-1:0] req_addr;
    reg  [`WC_DATA_W-1:0] req_wdata;
    reg  [`WC_STRB_W-1:0] req_wstrb;
    wire                 rsp_valid;
    wire [`WC_DATA_W-1:0] rsp_rdata;
    wire                 rsp_hit;
    wire                 rsp_err;

    wire                 mem_req_valid;
    wire                 mem_req_write;
    wire [`WC_ADDR_W-1:0] mem_req_addr;
    wire [`WC_DATA_W-1:0] mem_req_wdata;
    reg                  mem_req_ready;
    reg                  mem_rsp_valid;
    reg  [`WC_DATA_W-1:0] mem_rsp_rdata;
    reg                  mem_rsp_err;

    wire [2:0]           dbg_refill_beats;
    wire                 dbg_crit_pulse;
    wire                 dbg_rsp_bypass;
    wire [3:0]           dbg_state;

    reg  [31:0] slow_mem   [0:1023];
    reg  [31:0] golden_mem [0:1023];

    reg  [3:0]  latency_cfg;
    reg         mem_busy;
    reg  [3:0]  mem_cnt;
    reg         mem_is_wr;
    reg  [13:0] mem_lat_addr;
    reg  [31:0] mem_lat_wdata;
    integer     cyc;
    integer     errors;
    integer     i;

    // 单次样本观测记录
    integer t_start;
    integer t_rsp;
    integer t_crit;            // 关键字旁路钩出现拍（无则 -1）
    integer beats_at_rsp;      // 应答拍已落定字拍数
    integer half_beats_seen;   // 半行阶段（beat_count 1..3）期间是否出现成品
    reg     bypass_at_rsp;

    waycache_top dut (
        .clk              (clk),
        .rst_n            (rst_n),
        .req_valid        (req_valid),
        .req_ready        (req_ready),
        .req_op           (req_op),
        .req_addr         (req_addr),
        .req_wdata        (req_wdata),
        .req_wstrb        (req_wstrb),
        .rsp_valid        (rsp_valid),
        .rsp_rdata        (rsp_rdata),
        .rsp_hit          (rsp_hit),
        .rsp_err          (rsp_err),
        .mem_req_valid    (mem_req_valid),
        .mem_req_write    (mem_req_write),
        .mem_req_addr     (mem_req_addr),
        .mem_req_wdata    (mem_req_wdata),
        .mem_req_ready    (mem_req_ready),
        .mem_rsp_valid    (mem_rsp_valid),
        .mem_rsp_rdata    (mem_rsp_rdata),
        .mem_rsp_err      (mem_rsp_err),
        .err_clear        (1'b0),
        .watchdog_limit   (16'd64),
        .err_sticky       (),
        .err_timeout      (),
        .err_count        (),
        .cnt_req          (),
        .cnt_rd_hit       (),
        .cnt_wr_hit       (),
        .cnt_miss         (),
        .cnt_wb           (),
        .cnt_maint        (),
        .cnt_way_conflict (),
        .dbg_state        (dbg_state),
        .dbg_victim_way   (),
        .dbg_hit_way      (),
        .dbg_byte_parity  (),
        .dbg_refill_beats (dbg_refill_beats),
        .dbg_crit_pulse   (dbg_crit_pulse),
        .dbg_rsp_bypass   (dbg_rsp_bypass)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 可调延迟慢存模型（固定 2 拍，保证时序确定可对拍）
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_req_ready <= 1'b1;
            mem_rsp_valid <= 1'b0;
            mem_rsp_rdata <= 32'd0;
            mem_rsp_err   <= 1'b0;
            mem_busy      <= 1'b0;
            mem_cnt       <= 4'd0;
            mem_is_wr     <= 1'b0;
            mem_lat_addr  <= 14'd0;
            mem_lat_wdata <= 32'd0;
            cyc           <= 0;
        end else begin
            cyc <= cyc + 1;
            mem_rsp_valid <= 1'b0;
            mem_rsp_err   <= 1'b0;
            if (!mem_busy) begin
                mem_req_ready <= 1'b1;
                if (mem_req_valid && mem_req_ready) begin
                    mem_busy      <= 1'b1;
                    mem_req_ready <= 1'b0;
                    mem_cnt       <= latency_cfg;
                    mem_is_wr     <= mem_req_write;
                    mem_lat_addr  <= mem_req_addr;
                    mem_lat_wdata <= mem_req_wdata;
                end
            end else begin
                if (mem_cnt == 4'd0) begin
                    mem_busy      <= 1'b0;
                    mem_req_ready <= 1'b1;
                    mem_rsp_valid <= 1'b1;
                    if (mem_is_wr) begin
                        slow_mem[mem_lat_addr[9:0]] <= mem_lat_wdata;
                    end else begin
                        mem_rsp_rdata <= slow_mem[mem_lat_addr[9:0]];
                    end
                end else begin
                    mem_cnt <= mem_cnt - 4'd1;
                end
            end
        end
    end

    // 逐拍时序采样（下降沿）：仅在首个缺失样本回填窗口记录，供时序采样核查。
    // 字段覆盖主状态、慢存请求/返回握手、回填落定拍数、关键字旁路钩与控制器应答。
    reg sampling;
    initial sampling = 1'b0;
    always @(negedge clk) begin
        if (rst_n && sampling) begin
            $display("REFILL_WAVE cyc=%0d state=%0d mem_req=%0d mem_rsp=%0d beats=%0d crit=%0d rsp_valid=%0d rsp_hit=%0d bypass=%0d",
                     cyc, dbg_state, mem_req_valid, mem_rsp_valid, dbg_refill_beats,
                     dbg_crit_pulse, rsp_valid, rsp_hit, dbg_rsp_bypass);
        end
    end

    // 逐拍回填监视器（下降沿采样，避开非阻塞赋值竞争）：
    // 慢存每返回一个读字拍，当场把该拍数据与黄金主存同址字对读，并记录回填进度。
    always @(negedge clk) begin
        if (rst_n && mem_rsp_valid && !mem_is_wr) begin
            $display("REFILL_BEAT cyc=%0d addr=0x%04x off=%0d beats=%0d rdata=0x%08x golden=0x%08x match=%0d",
                     cyc, mem_lat_addr, mem_lat_addr[1:0], dbg_refill_beats,
                     mem_rsp_rdata, golden_mem[mem_lat_addr[9:0]],
                     mem_rsp_rdata === golden_mem[mem_lat_addr[9:0]]);
        end
    end

    // 半行成品监视：下降沿采样，避开 DUT 非阻塞赋值竞争。
    // 回填进行中（已落定 1..3 拍）若控制器吐出成品即记录；命中应答 rsp_hit=1 不计入。
    // 行末字在第 4 拍由旁路抢返的情形改由 SAMPLE 的 bypass 字段统一归并。
    always @(negedge clk) begin
        if (rst_n && rsp_valid && !rsp_hit
            && (dbg_refill_beats >= 3'd1) && (dbg_refill_beats < 3'd4)) begin
            half_beats_seen = half_beats_seen + 1;
        end
        if (rst_n && dbg_crit_pulse && t_crit < 0) begin
            t_crit = cyc;
        end
    end

    task automatic sample_read(input integer sid, input [13:0] addr, input exp_hit, input [8*16-1:0] label);
        integer t0;
        begin
            latency_cfg = 4'd2;
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            t0              = cyc;
            t_start         = cyc;
            t_crit          = -1;
            half_beats_seen = 0;
            bypass_at_rsp   = 1'b0;
            beats_at_rsp    = 0;
            req_valid = 1'b1;
            req_op    = `WC_OP_READ;
            req_addr  = addr;
            req_wdata = 32'd0;
            req_wstrb = 4'b0000;
            @(negedge clk);
            req_valid = 1'b0;
            while (!rsp_valid) @(negedge clk);
            t_rsp         = cyc;
            beats_at_rsp  = dbg_refill_beats;
            bypass_at_rsp = dbg_rsp_bypass;
            // half_product=1 表示该缺失样本由关键字旁路抢返交数（半行阶段可交付，
            // 含行末字在装满拍经旁路交数）；整行落定策略下恒为 0。
            $display("SAMPLE id=%0d label=%0s addr=0x%04x off=%0d exp_hit=%0d rsp_hit=%0d rsp_cyc=%0d wait_cyc=%0d beats_at_rsp=%0d bypass=%0d half_product=%0d rdata=0x%08x golden=0x%08x",
                     sid, label, addr, addr[1:0], exp_hit, rsp_hit, t_rsp, (t_rsp - t_start),
                     beats_at_rsp, bypass_at_rsp, (bypass_at_rsp ? 1 : 0),
                     rsp_rdata, golden_mem[addr[9:0]]);
            if (rsp_err || rsp_hit !== exp_hit || rsp_rdata !== golden_mem[addr[9:0]]) begin
                $display("FAIL_SAMPLE id=%0d addr=0x%04x got=0x%08x exp=0x%08x",
                         sid, addr, rsp_rdata, golden_mem[addr[9:0]]);
                errors = errors + 1;
            end
            // 无缺失对照必须始终是查表命中，绝不经过旁路抢返
            if (exp_hit && (bypass_at_rsp || !rsp_hit)) begin
                $display("FAIL_HIT_PATH id=%0d bypass=%0d rsp_hit=%0d", sid, bypass_at_rsp, rsp_hit);
                errors = errors + 1;
            end
            // 半行阶段（落定 1..3 拍）成品断言：仅目标字位于行首/行中（off<3）时可在半行交数
            if (!exp_hit && addr[1:0] < 2'd3) begin
`ifdef WC_REFILL_CRIT_FIRST
                if (half_beats_seen != 1) begin
                    $display("FAIL_HALF_CRIT id=%0d off=%0d half_beats=%0d expect=1", sid, addr[1:0], half_beats_seen);
                    errors = errors + 1;
                end
`else
                if (half_beats_seen != 0) begin
                    $display("FAIL_HALF_LINE id=%0d off=%0d half_beats=%0d expect=0", sid, addr[1:0], half_beats_seen);
                    errors = errors + 1;
                end
`endif
            end
            // 行末字（off=3）在两档下都不会落在“半行”窗口：抢返也恰在装满拍交数
            if (!exp_hit && addr[1:0] == 2'd3 && half_beats_seen != 0) begin
                $display("FAIL_TAIL_WINDOW id=%0d half_beats=%0d expect=0", sid, half_beats_seen);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors      = 0;
        latency_cfg = 4'd2;
        req_valid   = 1'b0;
        req_op      = 2'd0;
        req_addr    = 14'd0;
        req_wdata   = 32'd0;
        req_wstrb   = 4'b0000;
        for (i = 0; i < 1024; i = i + 1) begin
            slow_mem[i]   = 32'h6A00_0000 ^ (i * 32'h0001_0007);
            golden_mem[i] = 32'h6A00_0000 ^ (i * 32'h0001_0007);
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 四个样本各自使用独立缓存组，保证前三个均为冷读缺失、第四个为纯命中对照
        sampling = 1'b1;
        sample_read(1, 14'h0030, 1'b0, "line_head_off0"); // 组12 行首字
        // 采样延至首样本整行四字装满，覆盖抢返策略“提前交数后后台补齐”全过程
        while (dbg_refill_beats < 3'd4) @(negedge clk);
        sampling = 1'b0;
        sample_read(2, 14'h003A, 1'b0, "line_mid_off2");  // 组14 行中字
        sample_read(3, 14'h003F, 1'b0, "line_tail_off3"); // 组15 行末字
        sample_read(4, 14'h0031, 1'b1, "no_miss_hit");    // 组12 同线再读，直接命中

`ifdef WC_REFILL_CRIT_FIRST
        $display("POLICY_TAG mode=crit_first half_line_expect=1");
`else
        $display("POLICY_TAG mode=line_done half_line_expect=0");
`endif

        $display("SUMMARY samples=4 errors=%0d", errors);
        if (errors == 0) begin
            $display("SIM_PASS refill_policy");
        end else begin
            $display("SIM_FAIL refill_policy errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule
