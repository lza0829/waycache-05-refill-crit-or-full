`include "waycache_defs.vh"

// 缺失回填控制单元：管理 4 字突发读地址步进与目标字捕获
module refill_fsm (
    input  wire                  clk,
    input  wire                  rst_n,

    input  wire                  start_refill,
    input  wire [`WC_TAG_W-1:0]  req_tag,
    input  wire [`WC_IDX_W-1:0]  req_set_idx,
    input  wire [`WC_OFF_W-1:0]  target_word_off,

    input  wire                  beat_done,
    input  wire [`WC_DATA_W-1:0] beat_rdata,
    input  wire                  abort_clear,

    output wire [`WC_OFF_W-1:0]  cur_word_idx,
    output wire [`WC_ADDR_W-1:0] refill_mem_addr,
    output wire                  refill_last_word,
    output reg  [`WC_DATA_W-1:0] captured_target_word,

    // 关键字旁路钩：目标关键字那一拍返回时组合拉高（与 beat_done 同拍有效）
    output wire                  crit_capture_pulse,
    // 回填拍数私有读：本行已经落定的字拍数（0..4），供观测与隔离私有计数
    output wire [2:0]            refill_beat_count
);
    reg [`WC_TAG_W-1:0] r_tag;
    reg [`WC_IDX_W-1:0] r_set;
    reg [`WC_OFF_W-1:0] r_target_off;
    reg [`WC_OFF_W-1:0] word_ptr;
    reg [2:0]           beat_count;

    assign cur_word_idx       = word_ptr;
    assign refill_mem_addr    = {r_tag, r_set, word_ptr};
    assign refill_last_word   = (word_ptr == 2'd3);
    // 旁路钩严格限定为“数据拍完成且当前字拍正是目标字偏移”，无寄存残留
    assign crit_capture_pulse = beat_done && (word_ptr == r_target_off);
    assign refill_beat_count  = beat_count;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_tag                <= {`WC_TAG_W{1'b0}};
            r_set                <= {`WC_IDX_W{1'b0}};
            r_target_off         <= {`WC_OFF_W{1'b0}};
            word_ptr             <= {`WC_OFF_W{1'b0}};
            beat_count           <= 3'd0;
            captured_target_word <= {`WC_DATA_W{1'b0}};
        end else if (abort_clear) begin
            word_ptr   <= {`WC_OFF_W{1'b0}};
            beat_count <= 3'd0;
        end else if (start_refill) begin
            r_tag        <= req_tag;
            r_set        <= req_set_idx;
            r_target_off <= target_word_off;
            word_ptr     <= {`WC_OFF_W{1'b0}};
            beat_count   <= 3'd0;
        end else if (beat_done) begin
            if (word_ptr == r_target_off) begin
                captured_target_word <= beat_rdata;
            end
            word_ptr   <= word_ptr + 2'd1;
            beat_count <= beat_count + 3'd1;
        end
    end
endmodule
