`timescale 1ns/1ps
`include "waycache_defs.vh"

// 双通道隔离并跑验证激励：通道甲与通道乙访问同组号不同数据时互不污染
module tb_dual_isolation;
    reg clk;
    reg rst_n;

    reg a_req_valid, b_req_valid;
    wire a_req_ready, b_req_ready;
    reg [1:0] a_req_op, b_req_op;
    reg [13:0] a_req_addr, b_req_addr;
    reg [31:0] a_req_wdata, b_req_wdata;
    reg [3:0]  a_req_wstrb, b_req_wstrb;
    wire a_rsp_valid, b_rsp_valid;
    wire [31:0] a_rsp_rdata, b_rsp_rdata;
    wire a_rsp_hit, b_rsp_hit, a_rsp_err, b_rsp_err;

    wire a_mem_req_valid, a_mem_req_write, b_mem_req_valid, b_mem_req_write;
    wire [13:0] a_mem_req_addr, b_mem_req_addr;
    wire [31:0] a_mem_req_wdata, b_mem_req_wdata;
    reg a_mem_req_ready, a_mem_rsp_valid, b_mem_req_ready, b_mem_rsp_valid;
    reg [31:0] a_mem_rsp_rdata, b_mem_rsp_rdata;
    wire [15:0] a_cnt_miss, a_cnt_wb, b_cnt_miss, b_cnt_wb;

    reg [31:0] mem_a [0:1023];
    reg [31:0] mem_b [0:1023];
    integer i;
    integer errors;

    // 双核回填拍数私有读接线（隔墙各自独立）
    wire [2:0] a_refill_beats;
    wire       a_crit_pulse;
    wire       a_rsp_bypass;
    wire [2:0] b_refill_beats;
    wire       b_crit_pulse;
    wire       b_rsp_bypass;
    integer   a_peak_beats;
    integer   b_peak_beats;
    integer   par_cyc;
    reg       a_saw_bypass;
    reg       b_saw_bypass;

    dual_bank_guard dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .a_req_valid     (a_req_valid),
        .a_req_ready     (a_req_ready),
        .a_req_op        (a_req_op),
        .a_req_addr      (a_req_addr),
        .a_req_wdata     (a_req_wdata),
        .a_req_wstrb     (a_req_wstrb),
        .a_rsp_valid     (a_rsp_valid),
        .a_rsp_rdata     (a_rsp_rdata),
        .a_rsp_hit       (a_rsp_hit),
        .a_rsp_err       (a_rsp_err),
        .a_mem_req_valid (a_mem_req_valid),
        .a_mem_req_write (a_mem_req_write),
        .a_mem_req_addr  (a_mem_req_addr),
        .a_mem_req_wdata (a_mem_req_wdata),
        .a_mem_req_ready (a_mem_req_ready),
        .a_mem_rsp_valid (a_mem_rsp_valid),
        .a_mem_rsp_rdata (a_mem_rsp_rdata),
        .a_mem_rsp_err   (1'b0),
        .a_cnt_miss      (a_cnt_miss),
        .a_cnt_wb        (a_cnt_wb),
        .b_req_valid     (b_req_valid),
        .b_req_ready     (b_req_ready),
        .b_req_op        (b_req_op),
        .b_req_addr      (b_req_addr),
        .b_req_wdata     (b_req_wdata),
        .b_req_wstrb     (b_req_wstrb),
        .b_rsp_valid     (b_rsp_valid),
        .b_rsp_rdata     (b_rsp_rdata),
        .b_rsp_hit       (b_rsp_hit),
        .b_rsp_err       (b_rsp_err),
        .b_mem_req_valid (b_mem_req_valid),
        .b_mem_req_write (b_mem_req_write),
        .b_mem_req_addr  (b_mem_req_addr),
        .b_mem_req_wdata (b_mem_req_wdata),
        .b_mem_req_ready (b_mem_req_ready),
        .b_mem_rsp_valid (b_mem_rsp_valid),
        .b_mem_rsp_rdata (b_mem_rsp_rdata),
        .b_mem_rsp_err   (1'b0),
        .b_cnt_miss      (b_cnt_miss),
        .b_cnt_wb        (b_cnt_wb),
        .a_dbg_refill_beats (a_refill_beats),
        .a_dbg_crit_pulse   (a_crit_pulse),
        .a_dbg_rsp_bypass   (a_rsp_bypass),
        .b_dbg_refill_beats (b_refill_beats),
        .b_dbg_crit_pulse   (b_crit_pulse),
        .b_dbg_rsp_bypass   (b_rsp_bypass)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 独立 1 拍响应慢存甲与乙
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_mem_req_ready <= 1'b1;
            a_mem_rsp_valid <= 1'b0;
            a_mem_rsp_rdata <= 32'd0;
            b_mem_req_ready <= 1'b1;
            b_mem_rsp_valid <= 1'b0;
            b_mem_rsp_rdata <= 32'd0;
        end else begin
            a_mem_rsp_valid <= 1'b0;
            if (a_mem_req_valid && a_mem_req_ready) begin
                a_mem_rsp_valid <= 1'b1;
                if (a_mem_req_write) mem_a[a_mem_req_addr[9:0]] <= a_mem_req_wdata;
                else a_mem_rsp_rdata <= mem_a[a_mem_req_addr[9:0]];
            end
            b_mem_rsp_valid <= 1'b0;
            if (b_mem_req_valid && b_mem_req_ready) begin
                b_mem_rsp_valid <= 1'b1;
                if (b_mem_req_write) mem_b[b_mem_req_addr[9:0]] <= b_mem_req_wdata;
                else b_mem_rsp_rdata <= mem_b[b_mem_req_addr[9:0]];
            end
        end
    end

    task automatic run_a(input [1:0] op, input [13:0] addr, input [31:0] wdata);
        begin
            @(negedge clk); while (!a_req_ready) @(negedge clk);
            a_req_valid = 1'b1; a_req_op = op; a_req_addr = addr; a_req_wdata = wdata; a_req_wstrb = 4'b1111;
            @(negedge clk); a_req_valid = 1'b0;
            while (!a_rsp_valid) @(posedge clk);
            $display("BANK_A op=%0d addr=0x%04x hit=%0d rdata=0x%08x", op, addr, a_rsp_hit, a_rsp_rdata);
        end
    endtask

    task automatic run_b(input [1:0] op, input [13:0] addr, input [31:0] wdata);
        begin
            @(negedge clk); while (!b_req_ready) @(negedge clk);
            b_req_valid = 1'b1; b_req_op = op; b_req_addr = addr; b_req_wdata = wdata; b_req_wstrb = 4'b1111;
            @(negedge clk); b_req_valid = 1'b0;
            while (!b_rsp_valid) @(posedge clk);
            $display("BANK_B op=%0d addr=0x%04x hit=%0d rdata=0x%08x", op, addr, b_rsp_hit, b_rsp_rdata);
        end
    endtask

    // 甲乙同拍发起的并行读缺失：两核回填在各自通道独立推进
    task automatic parallel_read_miss(input [13:0] addr_a, input [13:0] addr_b);
        begin
            @(negedge clk);
            while (!a_req_ready || !b_req_ready) @(negedge clk);
            a_req_valid = 1'b1; a_req_op = `WC_OP_READ; a_req_addr = addr_a; a_req_wdata = 32'd0; a_req_wstrb = 4'b0000;
            b_req_valid = 1'b1; b_req_op = `WC_OP_READ; b_req_addr = addr_b; b_req_wdata = 32'd0; b_req_wstrb = 4'b0000;
            @(negedge clk);
            a_req_valid = 1'b0;
            b_req_valid = 1'b0;
            a_peak_beats = 0;
            b_peak_beats = 0;
            a_saw_bypass = 1'b0;
            b_saw_bypass = 1'b0;
            par_cyc      = 0;
            // 先等两通道各自交数（抢返策略可能在半行阶段即返回）
            while (!a_rsp_valid || !b_rsp_valid) begin
                @(negedge clk);
                par_cyc = par_cyc + 1;
                if (a_refill_beats > a_peak_beats) a_peak_beats = a_refill_beats;
                if (b_refill_beats > b_peak_beats) b_peak_beats = b_refill_beats;
                if (a_rsp_bypass) a_saw_bypass = 1'b1;
                if (b_rsp_bypass) b_saw_bypass = 1'b1;
            end
            if (a_rsp_bypass) a_saw_bypass = 1'b1;
            if (b_rsp_bypass) b_saw_bypass = 1'b1;
            // 应答后继续采样，确认两核后台把四字突发各自独立补齐到 4 拍，
            // 抢返策略下提前交数不能打断本行剩余字拍的私有回填进度。
            while (a_refill_beats < 3'd4 || b_refill_beats < 3'd4) begin
                @(negedge clk);
                par_cyc = par_cyc + 1;
                if (a_refill_beats > a_peak_beats) a_peak_beats = a_refill_beats;
                if (b_refill_beats > b_peak_beats) b_peak_beats = b_refill_beats;
                if (par_cyc > 200) begin
                    $display("FAIL_PARALLEL_TIMEOUT a_beats=%0d b_beats=%0d", a_refill_beats, b_refill_beats);
                    errors = errors + 1;
                    disable parallel_read_miss;
                end
            end
            $display("PARALLEL_MISS addr_a=0x%04x addr_b=0x%04x a_peak_beats=%0d b_peak_beats=%0d parallel_cyc=%0d a_bypass=%0d b_bypass=%0d",
                     addr_a, addr_b, a_peak_beats, b_peak_beats, par_cyc, a_saw_bypass, b_saw_bypass);
        end
    endtask

    initial begin
        errors = 0;
        a_req_valid = 1'b0; b_req_valid = 1'b0;
        a_req_op = 2'd0; b_req_op = 2'd0;
        a_req_addr = 14'd0; b_req_addr = 14'd0;
        a_req_wdata = 32'd0; b_req_wdata = 32'd0;
        a_req_wstrb = 4'b1111; b_req_wstrb = 4'b1111;
        for (i = 0; i < 1024; i = i + 1) begin
            mem_a[i] = 32'hAA00_0000 | i;
            mem_b[i] = 32'hBB00_0000 | i;
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 甲乙同时访问相同字地址 0x0010（组 4），写入截然不同的数据
        run_a(`WC_OP_WRITE, 14'h0010, 32'hA1A1_0010);
        run_b(`WC_OP_WRITE, 14'h0010, 32'hB2B2_0010);

        // 甲触发组 4 三路冲突替换写回，不应影响乙的命中与数据
        run_a(`WC_OP_WRITE, 14'h0050, 32'hA1A1_0050);
        run_a(`WC_OP_WRITE, 14'h0090, 32'hA1A1_0090);

        run_b(`WC_OP_READ,  14'h0010, 32'd0);
        if (!b_rsp_hit || b_rsp_rdata !== 32'hB2B2_0010 || b_cnt_wb !== 16'd0) errors = errors + 1;

        run_a(`WC_OP_READ,  14'h0010, 32'd0);
        if (a_rsp_rdata !== 32'hA1A1_0010 || a_cnt_wb < 16'd1) errors = errors + 1;

        // 双核同拍并行读缺失（不同组冷地址）：回填拍数私有读须各自独立推进到 4，
        // 任一方的回填进度都不得被另一方波及，且返回数据各自等于本核慢存真值。
        parallel_read_miss(14'h0200, 14'h0240);
        if (a_peak_beats < 4 || b_peak_beats < 4) begin
            $display("FAIL_PARALLEL_BEATS a_peak=%0d b_peak=%0d", a_peak_beats, b_peak_beats);
            errors = errors + 1;
        end
        if (a_rsp_rdata !== mem_a[10'h200] || b_rsp_rdata !== mem_b[10'h240]) begin
            $display("FAIL_PARALLEL_DATA a=0x%08x b=0x%08x", a_rsp_rdata, b_rsp_rdata);
            errors = errors + 1;
        end
        $display("DUAL_BEATS a_peak=%0d b_peak=%0d a_bypass=%0d b_bypass=%0d",
                 a_peak_beats, b_peak_beats, a_saw_bypass, b_saw_bypass);

        $display("SUMMARY a_miss=%0d a_wb=%0d b_miss=%0d b_wb=%0d errors=%0d",
                 a_cnt_miss, a_cnt_wb, b_cnt_miss, b_cnt_wb, errors);
        if (errors == 0) begin
            $display("SIM_PASS dual_isolation");
        end else begin
            $display("SIM_FAIL dual_isolation errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule
