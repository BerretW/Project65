// =============================================================
// SRAM_CONTROLLER - External SRAM Memory Controller & Clear Engine
// =============================================================
// Interfaces with physical SRAM, multiplexes access between CPU reads/writes,
// VGA rendering, and background memory clear operation.
// =============================================================

module sram_controller (
    input clk,
    input reset,

    // Control Interface
    input clear_start,
    output reg clear_busy,

    // CPU Interface
    input [18:0] cpu_addr_full,
    input write_req,
    input [7:0] write_val,
    output reg write_done,
    output wire write_busy,
    input lv_cs,
    input n_mem_r,
    input n_mem_w,
    input [3:0] lv_addr,
    output [7:0] sram_read_val,

    // VGA Interface
    input video_on,
    input [18:0] active_vga_addr,

    // Physical SRAM Interface
    output [18:0] sram_addr,
    inout  [7:0]  sram_data,
    output        sram_ce_n,
    output        sram_oe_n,
    output        sram_we_n
);

    reg clear_tick = 1'b0;
    reg [18:0] clear_ptr = 19'h0;
    localparam [18:0] CLEAR_LAST_ADDR = 19'h7FFFF;

    localparam [1:0] WRITE_IDLE = 2'd0;
    localparam [1:0] WRITE_ACTIVE = 2'd1;
    localparam [1:0] WRITE_HOLD = 2'd2;
    localparam [1:0] WRITE_WAIT = 2'd3;
    reg [1:0] write_state = WRITE_IDLE;
    reg [18:0] write_addr_latched = 19'h0;
    reg [7:0] write_val_latched = 8'h00;

    wire cpu_sram_access = !lv_cs && (lv_addr == 4'h4) && (!n_mem_r || !n_mem_w);
    wire cpu_sram_read = cpu_sram_access && !n_mem_r && n_mem_w;
    assign write_busy = write_state != WRITE_IDLE;

    // Clear busy logic
    always @(posedge clk) begin
        if (reset) begin
            clear_busy <= 1'b0;
            clear_ptr  <= 19'h0;
            clear_tick <= 1'b0;
        end else if (clear_start && !clear_busy) begin
            clear_busy <= 1'b1;
            clear_ptr  <= 19'h0;
            clear_tick <= 1'b0;
        end else if (clear_busy) begin
            clear_tick <= ~clear_tick;
            if (clear_tick) begin
                if (clear_ptr == CLEAR_LAST_ADDR) begin
                    clear_busy <= 1'b0;
                end else begin
                    clear_ptr <= clear_ptr + 19'd1;
                end
            end
        end
    end

    always @(posedge clk) begin
        write_done <= 1'b0;
        if (reset) begin
            write_state <= WRITE_IDLE;
            write_addr_latched <= 19'h0;
            write_val_latched <= 8'h00;
            write_done <= 1'b0;
        end else begin
            case (write_state)
                WRITE_IDLE: begin
                    if (write_req && !clear_busy) begin
                        write_addr_latched <= cpu_addr_full;
                        write_val_latched <= write_val;
                        write_state <= WRITE_ACTIVE;
                    end
                end
                WRITE_ACTIVE: write_state <= WRITE_HOLD;
                WRITE_HOLD: begin
                    write_state <= WRITE_WAIT;
                    write_done <= 1'b1;
                end
                WRITE_WAIT: begin
                    if (!write_req)
                        write_state <= WRITE_IDLE;
                end
                default: write_state <= WRITE_IDLE;
            endcase
        end
    end

    // Physical SRAM signals assignment
    assign sram_ce_n = 1'b0;
    assign sram_oe_n = !((cpu_sram_read && !clear_busy && !write_busy) ||
                         (video_on && !clear_busy && !cpu_sram_access && !write_busy));
    assign sram_we_n = !((clear_busy && !clear_tick) ||
                         (write_state == WRITE_ACTIVE && !clear_busy));

    assign sram_addr = clear_busy ? clear_ptr :
                       (write_busy ? write_addr_latched :
                       (cpu_sram_access ? cpu_addr_full :
                       (video_on ? active_vga_addr : cpu_addr_full)));
    assign sram_data = (clear_busy && !clear_tick) ? 8'h00 :
                       (write_state == WRITE_ACTIVE || write_state == WRITE_HOLD) ?
                       write_val_latched : 8'bz;

    // Data read by the CPU from SRAM
    assign sram_read_val = sram_data;

endmodule
