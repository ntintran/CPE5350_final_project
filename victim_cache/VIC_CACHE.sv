`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12/01/2026 10:37:03 AM
// Design Name: 
// Module Name: VIC_CACHE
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


module VIC_CACHE #(
    parameter integer NUM_BLOCKS = 4,
    parameter integer BLOCK_SIZE = 4, // 32-bit words per line
    localparam integer BLOCK_ADDR_WIDTH = 32 - 2 - $clog2(BLOCK_SIZE),
    localparam integer LINE_DATA_WIDTH = BLOCK_SIZE * 32
) (
    input  wire CLK,
    input  wire RST, // Active-high synchronous reset

    // Combinational lookup by block address. Word 0 is in bits [31:0].
    input  wire [BLOCK_ADDR_WIDTH-1:0] lookup_block_addr,
    output logic                      lookup_hit,
    output logic [LINE_DATA_WIDTH-1:0] lookup_line,

    // Commit one update on the rising edge of CLK.
    // Insert uses the replacement policy. Swap updates the matching entry.
    input  wire                        insert_en,
    input  wire                        swap_en,
    input  wire                        evicted_valid,
    input  wire [BLOCK_ADDR_WIDTH-1:0]  evicted_block_addr,
    input  wire [LINE_DATA_WIDTH-1:0]   evicted_line
);
    localparam int HIT_IDX_WIDTH = (NUM_BLOCKS > 1) ? $clog2(NUM_BLOCKS) : 1;

    logic [31:0] data [0:NUM_BLOCKS-1][0:BLOCK_SIZE-1];
    logic [BLOCK_ADDR_WIDTH-1:0] stored_block_addr [0:NUM_BLOCKS-1];
    logic valid [0:NUM_BLOCKS-1];
    logic [HIT_IDX_WIDTH-1:0] hit_idx;

    // Each element is an entry index. The order runs from oldest to newest.
    logic [HIT_IDX_WIDTH-1:0] lru_order [0:NUM_BLOCKS-1];
    logic [HIT_IDX_WIDTH-1:0] write_idx, write_rank;
    wire swap_hit = swap_en && lookup_hit;

    always_comb begin
        lookup_hit  = 1'b0;
        hit_idx     = '0;
        lookup_line = '0;

        for (int i = 0; i < NUM_BLOCKS; i++) begin
            if (valid[i] && (stored_block_addr[i] == lookup_block_addr)) begin
                lookup_hit = 1'b1;
                hit_idx    = HIT_IDX_WIDTH'(i);
            end
        end

        if (lookup_hit)
            for (int word_idx = 0; word_idx < BLOCK_SIZE; word_idx++)
                lookup_line[word_idx*32 +: 32] = data[hit_idx][word_idx];
    end

    always_comb begin
        write_idx = lru_order[0];
        // Scanning from high to low picks the lowest-numbered free entry.
        for (int i = NUM_BLOCKS - 1; i >= 0; i--)
            if (!valid[i])
                write_idx = HIT_IDX_WIDTH'(i);

        if (swap_hit)
            write_idx = hit_idx;

        write_rank = '0;
        for (int rank = 0; rank < NUM_BLOCKS; rank++)
            if (lru_order[rank] == write_idx)
                write_rank = HIT_IDX_WIDTH'(rank);
    end

    always_ff @(posedge CLK) begin
        if (RST) begin
            for (int i = 0; i < NUM_BLOCKS; i++) begin
                valid[i]     <= 1'b0;
                lru_order[i] <= HIT_IDX_WIDTH'(i);
            end
        end else if (swap_hit || (insert_en && evicted_valid)) begin
            valid[write_idx] <= evicted_valid;
            if (evicted_valid) begin
                stored_block_addr[write_idx] <= evicted_block_addr;
                for (int word_idx = 0; word_idx < BLOCK_SIZE; word_idx++)
                    data[write_idx][word_idx] <= evicted_line[word_idx*32 +: 32];

                // Remove the written entry from its old rank and make it MRU.
                for (int rank = 0; rank < NUM_BLOCKS - 1; rank++)
                    if (rank >= int'(write_rank))
                        lru_order[rank] <= lru_order[rank+1];
                lru_order[NUM_BLOCKS-1] <= write_idx;
            end
        end
    end
endmodule
