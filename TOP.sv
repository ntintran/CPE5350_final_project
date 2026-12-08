`timescale 1ns / 1ps
`default_nettype none
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/18/2026 06:40:56 PM
// Design Name: 
// Module Name: TOP
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module TOP #(
    parameter string MEMFILE = "test.mem",
    parameter int unsigned DEBOUNCE_CYCLES = 500_000 // 10 ms at 50 MHz
) (
    input  wire        clk,
    input  wire [15:0] switches,
    input  wire [4:0]  buttons,
    output wire [15:0] leds,
    output wire [3:0]  an,
    output wire [7:0]  segs
);
    // The XDC constrains this BUFG output as a divide-by-two clock.
    logic clk_div2 = 1'b0;
    wire s_clk;
    always_ff @(posedge clk)
        clk_div2 <= ~clk_div2;

    BUFG s_clk_bufg_inst (.I(clk_div2), .O(s_clk));

    // Up resets the board logic. Initial ones also assert reset at configuration.
    (* ASYNC_REG = "TRUE" *) logic [1:0] reset_sync = 2'b11;
    (* ASYNC_REG = "TRUE" *) logic [1:0] center_sync = '0;
    (* ASYNC_REG = "TRUE" *) logic [15:0] switches_meta, switches_sync;
    wire rst = reset_sync[1];

    always_ff @(posedge s_clk) begin
        reset_sync <= {reset_sync[0], buttons[3]};
        center_sync <= {center_sync[0], buttons[4]};
        switches_meta <= switches;
        switches_sync <= switches_meta;
    end

    // Debounce both edges so holding or releasing Center cannot start extra reads.
    localparam int DEBOUNCE_WIDTH = (DEBOUNCE_CYCLES > 1) ? $clog2(DEBOUNCE_CYCLES) : 1;
    localparam logic [DEBOUNCE_WIDTH-1:0] DEBOUNCE_LIMIT = DEBOUNCE_WIDTH'(DEBOUNCE_CYCLES - 1);
    logic [DEBOUNCE_WIDTH-1:0] debounce_count;
    logic center_pressed, center_previous;
    wire read_pressed = center_pressed && !center_previous;

    always_ff @(posedge s_clk) begin
        if (rst) begin
            debounce_count <= '0;
            center_pressed <= 1'b0;
            center_previous <= 1'b0;
        end else begin
            center_previous <= center_pressed;
            if (center_sync[1] == center_pressed) begin
                debounce_count <= '0;
            end else if (debounce_count == DEBOUNCE_LIMIT) begin
                center_pressed <= center_sync[1];
                debounce_count <= '0;
            end else begin
                debounce_count <= debounce_count + 1'b1;
            end
        end
    end

    typedef enum logic [1:0] {IDLE, SEND_REQUEST, WAIT_RESPONSE} request_state_t;
    request_state_t state;
    wire manual_busy = (state != IDLE);
    logic [31:0] manual_addr;

    wire bench_mode = switches_sync[14];
    wire bench_busy, bench_done, bench_req_valid;
    wire [31:0] bench_req_addr;
    wire bench_start = read_pressed && bench_mode && !manual_busy && !bench_busy;
    // The start edge clears any lines left by manual reads or an earlier run.
    wire cache_rst = rst || bench_start;

    wire req_valid = bench_busy ? bench_req_valid : (state == SEND_REQUEST);
    wire [31:0] req_addr = bench_busy ? bench_req_addr : manual_addr;
    wire req_ready, rsp_valid;
    wire [31:0] rsp_rdata;
    wire rsp_from_victim, victim_swap_commit;

    wire mem_req_valid, mem_req_ready, mem_rsp_valid;
    wire [31:0] mem_req_addr;
    wire [127:0] mem_rsp_data;

    CACHE cache_inst (
        .CLK(s_clk), .RST(cache_rst),
        .req_valid(req_valid), .req_ready(req_ready), .req_addr(req_addr),
        .rsp_valid(rsp_valid), .rsp_rdata(rsp_rdata),
        .mem_req_valid(mem_req_valid), .mem_req_ready(mem_req_ready),
        .mem_req_addr(mem_req_addr),
        .mem_rsp_valid(mem_rsp_valid), .mem_rsp_data(mem_rsp_data),
        .rsp_from_victim(rsp_from_victim), .victim_swap_commit(victim_swap_commit)
    );

    MEM #(.MEMFILE(MEMFILE)) mem_inst (
        .clk(s_clk), .rst(cache_rst), .imem_a(mem_req_addr),
        .mem_req_valid(mem_req_valid), .mem_req_ready(mem_req_ready),
        .mem_rsp_valid(mem_rsp_valid), .mem_rsp_data(mem_rsp_data)
    );

    wire [31:0] bench_reads, bench_main_hits, bench_victim_hits;
    wire [31:0] bench_refills, bench_swaps, bench_latency_cycles;

    CACHE_BENCHMARK benchmark_inst (
        .clk(s_clk), .rst(rst), .start(bench_start),
        .trace_select(switches_sync[13]), .five_line_select(switches_sync[12]),
        .revisit_select(switches_sync[11]),
        .filter_select(switches_sync[10]),
        .req_ready(req_ready), .rsp_valid(rsp_valid), .rsp_from_victim(rsp_from_victim),
        .mem_req_accepted(mem_req_valid && mem_req_ready),
        .victim_swap_commit(victim_swap_commit),
        .req_valid(bench_req_valid), .req_addr(bench_req_addr), .busy(bench_busy), .done(bench_done),
        .completed_reads(bench_reads), .main_hits(bench_main_hits), .victim_hits(bench_victim_hits),
        .refills(bench_refills), .swaps(bench_swaps), .latency_cycles(bench_latency_cycles)
    );

    logic done, missed;
    logic [31:0] last_read_data;

    always_ff @(posedge s_clk) begin
        if (cache_rst) begin
            state <= IDLE;
            manual_addr <= '0;
            last_read_data <= '0;
            done <= 1'b0;
            missed <= 1'b0;
        end else begin
            case (state)
                IDLE: if (read_pressed && !bench_mode && !bench_busy) begin
                    // SW[12:0] covers all 8192 ROM words as aligned byte addresses.
                    manual_addr <= {17'b0, switches_sync[12:0], 2'b00};
                    done <= 1'b0;
                    missed <= 1'b0;
                    state <= SEND_REQUEST;
                end

                SEND_REQUEST: if (req_ready)
                    state <= WAIT_RESPONSE;

                WAIT_RESPONSE: begin
                    if (mem_req_valid && mem_req_ready)
                        missed <= 1'b1;

                    if (rsp_valid) begin
                        last_read_data <= rsp_rdata;
                        done <= 1'b1;
                        state <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

    logic [31:0] benchmark_page;
    always_comb begin
        case (switches_sync[2:0])
            3'd0: benchmark_page = bench_reads;
            3'd1: benchmark_page = bench_main_hits;
            3'd2: benchmark_page = bench_victim_hits;
            3'd3: benchmark_page = bench_refills;
            3'd4: benchmark_page = bench_swaps;
            3'd5: benchmark_page = bench_latency_cycles;
            default: benchmark_page = '0;
        endcase
    end

    wire display_valid = bench_mode ? bench_done : done;
    wire [31:0] display_word = bench_mode ? benchmark_page : last_read_data;
    wire [15:0] display_data = switches_sync[15] ? display_word[31:16] : display_word[15:0];
    assign leds = bench_mode ? {bench_done, 2'b00, bench_busy, display_data[11:0]}
                             : {done, done && missed, done && !missed, manual_busy, last_read_data[11:0]};

    // SW15 selects which half of the 32-bit result to show in hex.
    logic [17:0] display_count;
    always_ff @(posedge s_clk) begin
        if (rst)
            display_count <= '0;
        else
            display_count <= display_count + 1'b1;
    end

    wire [1:0] digit = display_count[17:16];
    wire [3:0] display_nibble = display_data[digit*4 +: 4];
    logic [6:0] glyph;

    // The XDC maps an[3] to the rightmost digit and segs[0] to the decimal point.
    assign an = display_valid ? ~(4'b1000 >> digit) : 4'b1111;
    assign segs = {glyph, 1'b1};

    always_comb begin
        case (display_nibble)
            4'h0: glyph = 7'b0000001;
            4'h1: glyph = 7'b1001111;
            4'h2: glyph = 7'b0010010;
            4'h3: glyph = 7'b0000110;
            4'h4: glyph = 7'b1001100;
            4'h5: glyph = 7'b0100100;
            4'h6: glyph = 7'b0100000;
            4'h7: glyph = 7'b0001111;
            4'h8: glyph = 7'b0000000;
            4'h9: glyph = 7'b0000100;
            4'hA: glyph = 7'b0001000;
            4'hB: glyph = 7'b1100000;
            4'hC: glyph = 7'b0110001;
            4'hD: glyph = 7'b1000010;
            4'hE: glyph = 7'b0110000;
            4'hF: glyph = 7'b0111000;
            default: glyph = 7'b1111111;
        endcase
    end
endmodule

// Kept in the registered TOP source so the Vivado project compiles both modules.
module CACHE_BENCHMARK #(
    parameter int unsigned READ_COUNT = 1024
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        start,
    input  wire        trace_select,
    input  wire        five_line_select,
    input  wire        revisit_select,
    input  wire        filter_select,
    input  wire        req_ready,
    input  wire        rsp_valid,
    input  wire        rsp_from_victim,
    input  wire        mem_req_accepted,
    input  wire        victim_swap_commit,
    output wire        req_valid,
    output wire [31:0] req_addr,
    output wire        busy,
    output wire        done,
    output logic [31:0] completed_reads,
    output logic [31:0] main_hits,
    output logic [31:0] victim_hits,
    output logic [31:0] refills,
    output logic [31:0] swaps,
    output logic [31:0] latency_cycles
);
    typedef enum logic [1:0] {IDLE, SEND_REQUEST, WAIT_RESPONSE, COMPLETE} state_t;
    state_t state;

    localparam int unsigned FIVE_LINE_READ_COUNT = 1000;
    // Top-left window coordinates for a 5x5 filter on a 128x30 image.
    localparam logic [6:0] FILTER_LAST_LEFT = 7'd123;
    localparam logic [4:0] FILTER_LAST_TOP  = 5'd25;
    localparam logic [2:0] FILTER_LAST_TAP  = 3'd4;

    logic selected_trace, selected_five_lines, selected_revisit, selected_filter;
    logic [2:0] trace_line_idx;
    logic [6:0] filter_left;
    logic [4:0] filter_top;
    logic [2:0] tap_column, tap_row;
    logic request_refilled;
    logic [31:0] cycle_count, request_cycle;

    // A stride of 0x400 bytes maps all directed-test lines to cache index zero.
    // Advance the trace only after the outstanding read completes.
    wire select_b = selected_trace ? (completed_reads[1:0] == 2'b11) : completed_reads[0];
    logic [2:0] line_number;
    logic last_conflict_read;
    always_comb begin
        if (selected_revisit) begin
            // SW11: A A B C D E F A. The final A tests whether A survived.
            case (completed_reads[2:0])
                3'd2: line_number = 3'd1; // B
                3'd3: line_number = 3'd2; // C
                3'd4: line_number = 3'd3; // D
                3'd5: line_number = 3'd4; // E
                3'd6: line_number = 3'd5; // F
                default: line_number = 3'd0; // A on reads 1, 2, and 8
            endcase
            last_conflict_read = (completed_reads == 32'd7);
        end else if (selected_five_lines) begin
            line_number = trace_line_idx;
            last_conflict_read = (completed_reads == FIVE_LINE_READ_COUNT - 1);
        end else begin
            line_number = {2'b00, select_b};
            last_conflict_read = (completed_reads == READ_COUNT - 1);
        end
    end

    // SW10: scan each 5x5 window in row order, then slide to the next pixel.
    wire [6:0] pixel_column = filter_left + {4'b0, tap_column};
    wire [4:0] pixel_row = filter_top + {2'b0, tap_row};
    wire last_filter_read = (filter_left == FILTER_LAST_LEFT) &&
                            (filter_top == FILTER_LAST_TOP) &&
                            (tap_column == FILTER_LAST_TAP) && (tap_row == FILTER_LAST_TAP);
    wire last_read = selected_filter ? last_filter_read : last_conflict_read;
    assign req_addr = selected_filter ? {18'b0, pixel_row, pixel_column, 2'b00}
                                      : {19'b0, line_number, 10'b0};
    assign req_valid = (state == SEND_REQUEST);
    assign busy = req_valid || (state == WAIT_RESPONSE);
    assign done = (state == COMPLETE);

    // Start is a pulse accepted in IDLE or COMPLETE. Results stay frozen in COMPLETE.
    always_ff @(posedge clk) begin
        if (rst || (start && !busy)) begin
            state <= rst ? IDLE : SEND_REQUEST;
            selected_trace <= trace_select;
            selected_five_lines <= five_line_select && !revisit_select && !filter_select;
            selected_revisit <= revisit_select && !filter_select;
            selected_filter <= filter_select;
            trace_line_idx <= '0;
            filter_left <= '0;
            filter_top <= '0;
            tap_column <= '0;
            tap_row <= '0;
            request_refilled <= 1'b0;
            cycle_count <= '0;
            request_cycle <= '0;
            completed_reads <= '0;
            main_hits <= '0;
            victim_hits <= '0;
            refills <= '0;
            swaps <= '0;
            latency_cycles <= '0;
        end else if (busy) begin
            cycle_count <= cycle_count + 1'b1;
            if (mem_req_accepted)
                refills <= refills + 1'b1;
            if (victim_swap_commit)
                swaps <= swaps + 1'b1;

            if (req_valid && req_ready) begin
                request_cycle <= cycle_count;
                request_refilled <= mem_req_accepted;
                state <= WAIT_RESPONSE;
            end else if (state == WAIT_RESPONSE) begin
                if (mem_req_accepted)
                    request_refilled <= 1'b1;

                if (rsp_valid) begin
                    completed_reads <= completed_reads + 1'b1;
                    latency_cycles <= latency_cycles + (cycle_count - request_cycle);
                    if (rsp_from_victim)
                        victim_hits <= victim_hits + 1'b1;
                    else if (!request_refilled && !mem_req_accepted)
                        main_hits <= main_hits + 1'b1;

                    if (selected_five_lines)
                        trace_line_idx <= (trace_line_idx == 3'd4) ? 3'd0 : trace_line_idx + 1'b1;

                    if (selected_filter && !last_filter_read) begin
                        if (tap_column != FILTER_LAST_TAP) begin
                            tap_column <= tap_column + 1'b1;
                        end else begin
                            tap_column <= '0;
                            if (tap_row != FILTER_LAST_TAP) begin
                                tap_row <= tap_row + 1'b1;
                            end else begin
                                tap_row <= '0;
                                if (filter_left == FILTER_LAST_LEFT) begin
                                    filter_left <= '0;
                                    filter_top <= filter_top + 1'b1;
                                end else begin
                                    filter_left <= filter_left + 1'b1;
                                end
                            end
                        end
                    end

                    state <= last_read ? COMPLETE : SEND_REQUEST;
                end
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (READ_COUNT == 0)
            $fatal(1, "READ_COUNT must be positive");
    end
`endif
endmodule

`default_nettype wire
