`timescale 1ns / 1ps
`default_nettype none

module VIC_CACHE #(
    parameter integer NUM_BLOCKS = 1,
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
endmodule

`default_nettype wire
