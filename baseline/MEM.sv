`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 11/17/2026 10:51:29 AM
// Design Name: 
// Module Name: MEM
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


module MEM #(
    parameter string MEMFILE     = "test.mem",
    parameter int    DEPTH_WORDS = 8192
)(
    input  wire         clk,
    input  wire         rst,
    input  wire [31:0]  imem_a,
    input  wire         mem_req_valid,
    output wire         mem_req_ready,
    output logic        mem_rsp_valid,
    output logic [127:0] mem_rsp_data
);

    (* rom_style = "block" *) logic [31:0] RAM [0:DEPTH_WORDS-1];

    initial begin
        if (MEMFILE == "") begin
            // Known data for the board demo, with the word index in the low bits.
            for (int word = 0; word < DEPTH_WORDS; word = word + 1)
                RAM[word] = 32'hCAFE_0000 ^ word;
        end else begin
            $readmemh(MEMFILE, RAM);
        end
    end

    typedef enum logic [1:0] {
        IDLE, READ_WORD, CAPTURE_WORD, RESPOND
    } state_t;
    
    state_t state;
    
    logic [29:0] word_addr;
    logic [1:0]  word_index;
    logic [31:0] ram_q;
    
    assign mem_req_ready = !rst && (state == IDLE);
    
    always_ff @(posedge clk) begin
        // Clocked RAM read. This register does not need reset.
        if (!rst && state == READ_WORD) begin
            if (word_addr < DEPTH_WORDS)
                ram_q <= RAM[word_addr];
            else
                ram_q <= 32'h00000013;
        end
    
        if (rst) begin
            state         <= IDLE;
            word_addr     <= '0;
            word_index    <= '0;
            mem_rsp_data  <= '0;
            mem_rsp_valid <= 1'b0;
        end else begin
            // Response valid is normally low.
            mem_rsp_valid <= 1'b0;
    
            case (state)
                IDLE: begin
                    if (mem_req_valid && mem_req_ready) begin
                        // Align to 16 bytes, then convert to a word index.
                        word_addr  <= {imem_a[31:4], 2'b00};
                        word_index <= 2'd0;
                        state      <= READ_WORD;
                    end
                end
    
                READ_WORD: begin
                    // RAM read above updates ram_q after this edge.
                    state <= CAPTURE_WORD;
                end
    
                CAPTURE_WORD: begin
                    // Capture the word read on the previous edge.
                    mem_rsp_data[word_index*32 +: 32] <= ram_q;
    
                    if (word_index == 2'd3) begin
                        state <= RESPOND;
                    end else begin
                        word_addr  <= word_addr + 30'd1;
                        word_index <= word_index + 2'd1;
                        state      <= READ_WORD;
                    end
                end
    
                RESPOND: begin
                    // All four words are now assembled.
                    mem_rsp_valid <= 1'b1;
                    state         <= IDLE;
                end
    
                default: state <= IDLE;
            endcase
        end
    end

endmodule
