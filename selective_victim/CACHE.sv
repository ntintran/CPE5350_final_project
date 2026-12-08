`timescale 1ns / 1ps
`default_nettype none

// Blocking, read-only, direct-mapped cache with a selective victim cache.
// BLOCK_SIZE is the number of 32-bit words per cache line.
// Defaults: 64 lines * 4 words * 4 bytes = 1 KiB.
// All requests use byte addresses and must be 32-bit word aligned.
module CACHE #(
    parameter integer NUM_BLOCKS = 64,
    parameter integer BLOCK_SIZE = 4
) (
    input  wire CLK,
    input  wire RST,

    // A request is accepted at a rising edge with req_valid && req_ready.
    input  wire        req_valid,
    output logic        req_ready,
    input  wire [31:0] req_addr,

    // One-cycle completion pulse; the receiver must always accept it.
    output logic        rsp_valid,
    output logic [31:0] rsp_rdata,

    // Memory accepts a line request on mem_req_valid && mem_req_ready.
    output logic        mem_req_valid,
    input  wire        mem_req_ready,
    output logic [31:0] mem_req_addr,

    // Memory responds once, at least one cycle after accepting its request.
    // Word 0 (at mem_req_addr) occupies mem_rsp_data[31:0].
    input  wire                    mem_rsp_valid,
    input  wire [BLOCK_SIZE*32-1:0] mem_rsp_data,

    // Benchmark events for the victim-cache variants.
    // rsp_from_victim accompanies rsp_valid; victim_swap_commit pulses at the swap edge.
    output wire                    rsp_from_victim,
    output wire                    victim_swap_commit
);
    localparam integer BYTE_OFFSET_SIZE = 2;
    localparam integer WORD_OFFSET_SIZE = $clog2(BLOCK_SIZE);
    localparam integer INDEX_SIZE       = $clog2(NUM_BLOCKS);
    localparam integer LINE_OFFSET_SIZE = BYTE_OFFSET_SIZE + WORD_OFFSET_SIZE;
    localparam integer TAG_SIZE         = 32 - INDEX_SIZE - LINE_OFFSET_SIZE;

    // The backing ROM covers 32 KiB. Keep one hit bit per ROM block.
    localparam integer HISTORY_BYTES      = 32 * 1024;
    localparam integer HISTORY_BLOCKS     = ((HISTORY_BYTES - 1) >> LINE_OFFSET_SIZE) + 1;
    localparam integer HISTORY_INDEX_SIZE = (HISTORY_BLOCKS > 1) ? $clog2(HISTORY_BLOCKS) : 1;

    logic [31:0] data [0:NUM_BLOCKS-1][0:BLOCK_SIZE-1];
    logic [TAG_SIZE-1:0] tags [0:NUM_BLOCKS-1];
    logic valid_bits [0:NUM_BLOCKS-1];
    logic [NUM_BLOCKS-1:0] sticky;
    logic [HISTORY_BLOCKS-1:0] hit_history;

    logic [31:0] saved_addr;
    logic [INDEX_SIZE-1:0] index;
    logic [WORD_OFFSET_SIZE-1:0] word_offset;
    logic [TAG_SIZE-1:0] request_tag;
    logic hit, victim_hit;
    logic capture_req, capture_hit, capture_victim, refill;
    logic response_from_victim;

    wire [BLOCK_SIZE*32-1:0] victim_line, evicted_line;
    wire [BLOCK_SIZE*32-1:0] fill_line = capture_victim ? victim_line : mem_rsp_data;
    wire [31-LINE_OFFSET_SIZE:0] request_block_addr = saved_addr[31:LINE_OFFSET_SIZE];
    wire [HISTORY_INDEX_SIZE-1:0] history_idx = HISTORY_INDEX_SIZE'(request_block_addr);
    wire history_in_range = saved_addr < HISTORY_BYTES;

    // An unprotected slot accepts the incoming block. A block with a set
    // hit bit can also take a protected slot.
    wire main_unprotected = !valid_bits[index] || !sticky[index];
    wire place_in_main = main_unprotected || (history_in_range && hit_history[history_idx]);
    wire promote_victim = capture_victim && place_in_main;
    wire touch_victim = capture_victim && !place_in_main;
    wire refill_victim = refill && !place_in_main;
    wire install_main = promote_victim || (refill && place_in_main);

    assign rsp_from_victim = rsp_valid && response_from_victim;
    assign victim_swap_commit = promote_victim && valid_bits[index];

    assign word_offset = saved_addr[BYTE_OFFSET_SIZE +: WORD_OFFSET_SIZE];
    assign index       = saved_addr[LINE_OFFSET_SIZE +: INDEX_SIZE];
    assign request_tag = saved_addr[31 -: TAG_SIZE];
    assign hit         = valid_bits[index] && (tags[index] == request_tag);
    assign mem_req_addr = {saved_addr[31:LINE_OFFSET_SIZE],
                          {LINE_OFFSET_SIZE{1'b0}}};

    CACHE_FSM controller (
        .CLK           (CLK),
        .RST           (RST),
        .req_valid     (req_valid),
        .hit           (hit),
        .victim_hit    (victim_hit),
        .mem_req_ready (mem_req_ready),
        .mem_rsp_valid (mem_rsp_valid),
        .req_ready     (req_ready),
        .capture_req   (capture_req),
        .capture_hit   (capture_hit),
        .capture_victim(capture_victim),
        .mem_req_valid (mem_req_valid),
        .refill        (refill),
        .rsp_valid     (rsp_valid)
    );
    
    // Both caches sample the old main line on the swap or refill edge.
    for (genvar word_idx = 0; word_idx < BLOCK_SIZE; word_idx = word_idx + 1) begin : pack_evicted_line
        assign evicted_line[word_idx*32 +: 32] = data[index][word_idx];
    end

    VIC_CACHE #(.NUM_BLOCKS(4), .BLOCK_SIZE(BLOCK_SIZE)) victim_cache (
        .CLK                (CLK),
        .RST                (RST),
        .lookup_block_addr  (request_block_addr),
        .lookup_hit         (victim_hit),
        .lookup_line        (victim_line),
        .insert_en          (refill),
        .swap_en            (promote_victim),
        .touch_en           (touch_victim),
        .evicted_valid      (refill_victim || valid_bits[index]),
        .evicted_block_addr (refill_victim ? request_block_addr : {tags[index], index}),
        .evicted_line       (refill_victim ? mem_rsp_data : evicted_line)
    );

    always_ff @(posedge CLK) begin
        if (RST) begin
            saved_addr           <= 32'b0;
            rsp_rdata            <= 32'b0;
            response_from_victim <= 1'b0;
            sticky               <= '0;
            hit_history          <= '0;
            // Invalid entries cannot hit, so their tags/data need no reset.
            for (integer i = 0; i < NUM_BLOCKS; i = i + 1)
                valid_bits[i] <= 1'b0;
        end else begin
            if (capture_req) begin
                saved_addr           <= req_addr;
                response_from_victim <= 1'b0;
            end

            if (capture_hit)
                rsp_rdata <= data[index][word_offset];

            if (refill || capture_victim) begin
                rsp_rdata            <= fill_line[word_offset*32 +: 32];
                response_from_victim <= capture_victim;
            end

            if (install_main) begin
                for (integer w = 0; w < BLOCK_SIZE; w = w + 1)
                    data[index][w] <= fill_line[w*32 +: 32];
                tags[index]       <= request_tag;
                valid_bits[index] <= 1'b1;
            end

            if (capture_hit || install_main) begin
                sticky[index] <= 1'b1;
                // A promotion into a protected slot consumes the incoming hit bit.
                if (history_in_range)
                    hit_history[history_idx] <= capture_hit || main_unprotected;
            end else if (touch_victim || refill_victim) begin
                sticky[index] <= 1'b0;
            end
        end
    end

`ifndef SYNTHESIS
    initial begin
        if (NUM_BLOCKS < 2 || (NUM_BLOCKS & (NUM_BLOCKS - 1)) != 0)
            $fatal(1, "NUM_BLOCKS must be a power of two, at least 2");
        if (BLOCK_SIZE < 2 || (BLOCK_SIZE & (BLOCK_SIZE - 1)) != 0)
            $fatal(1, "BLOCK_SIZE must be a power of two, at least 2");
        if (TAG_SIZE < 1)
            $fatal(1, "Cache dimensions must leave at least one address tag bit");
    end

    always @(posedge CLK) begin
        if (!RST && capture_req)
            assert (req_addr[1:0] == 2'b00)
                else $fatal(1, "Unaligned cache read: %h", req_addr);
    end
`endif
endmodule

`default_nettype wire
