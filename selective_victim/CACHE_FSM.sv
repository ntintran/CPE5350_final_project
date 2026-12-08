`timescale 1ns / 1ps
`default_nettype none

// Controller for CACHE: one outstanding read, with variable memory latency.
// Reset is active-high and synchronous to the rising edge of CLK.
module CACHE_FSM (
    input  wire CLK,
    input  wire RST,
    input  wire req_valid,
    input  wire hit,
    input  wire victim_hit,
    input  wire mem_req_ready,
    input  wire mem_rsp_valid,

    output logic req_ready,
    output logic capture_req,
    output logic capture_hit,
    output logic capture_victim,
    output logic mem_req_valid,
    output logic refill,
    output logic rsp_valid
);
    typedef enum logic [2:0] {
        ST_IDLE,
        ST_LOOKUP,
        ST_MEM_REQUEST,
        ST_MEM_WAIT,
        ST_RESPOND
    } state_type;

    state_type PS, NS;

    always_ff @(posedge CLK) begin
        if (RST)
            PS <= ST_IDLE;
        else
            PS <= NS;
    end

    always_comb begin
        NS             = PS;
        req_ready      = 1'b0;
        capture_req    = 1'b0;
        capture_hit    = 1'b0;
        capture_victim = 1'b0;
        mem_req_valid  = 1'b0;
        refill         = 1'b0;
        rsp_valid      = 1'b0;

        if (!RST) begin
            case (PS)
                ST_IDLE: begin
                    req_ready = 1'b1;
                    if (req_valid) begin
                        capture_req = 1'b1;
                        NS = ST_LOOKUP;
                    end
                end

                ST_LOOKUP: begin
                    if (hit) begin
                        capture_hit = 1'b1;
                        NS = ST_RESPOND;
                    end else if (victim_hit) begin
                        capture_victim = 1'b1;
                        NS = ST_RESPOND;
                    end else begin
                        NS = ST_MEM_REQUEST;
                    end
                end

                ST_MEM_REQUEST: begin
                    mem_req_valid = 1'b1;
                    if (mem_req_ready)
                        NS = ST_MEM_WAIT;
                end

                ST_MEM_WAIT: begin
                    if (mem_rsp_valid) begin
                        refill = 1'b1;
                        NS = ST_RESPOND;
                    end
                end

                ST_RESPOND: begin
                    rsp_valid = 1'b1;
                    NS = ST_IDLE;
                end

                default: NS = ST_IDLE;
            endcase
        end
    end
endmodule 

`default_nettype wire
