// =============================================================
// VGA_VIDEO_GEN - VGA Text & Graphics Pixel Generator
// =============================================================
// Manages display memory addresses, contains internal Font RAM (1024 bytes),
// handles character fetching/rendering, and produces RGB pixel outputs.
// =============================================================

module vga_video_gen (
    input clk,
    input reset,

    // Timing Inputs
    input [9:0] h_cnt,
    input [9:0] v_cnt,
    input video_on,

    // Control Registers
    input [7:0] mode,
    input [7:0] reg_bg_color,
    input [18:0] cursor_addr,
    input clear_busy,

    // Font RAM CPU Programming Interface
    input font_write_en,
    input [9:0] font_addr,
    input [7:0] font_write_data,
    output reg [7:0] font_read_data,

    // SRAM Interface
    input [7:0] sram_data,
    output [18:0] active_vga_addr,

    // RGB Outputs
    output reg [2:0] red,
    output reg [2:0] green,
    output reg [2:0] blue
);

    // Font memory: 128 characters × 8 rows = 1024 bytes
    (* ramstyle = "M9K" *) reg [7:0] font_mem [0:1023];

    // Both ports must use synchronous reads to infer a true dual-port M9K.
    // MAX 10 SC devices require the host to upload the font after configuration.
    always @(posedge clk) begin
        if (font_write_en)
            font_mem[font_addr] <= font_write_data;
        font_read_data <= font_mem[font_addr];
    end

    // TEXT MODE timing extraction: 80 columns x 60 rows (8x8 characters)
    wire [6:0] text_col  = h_cnt[9:3];      // 0..79 (character column)
    wire [5:0] text_row  = v_cnt[8:3];      // 0..59 (character row)
    wire [2:0] char_line = v_cnt[2:0];      // 0..7  (pixel row inside character)

    // Linear SRAM address for Text Mode (row * 80 + col)
    wire [18:0] text_sram_addr = ({13'd0, text_row} * 7'd80) + {12'd0, text_col};

    // Graphics mode VGA linear address counter
    reg [18:0] vga_addr = 19'd0;

    always @(posedge clk) begin
        if (reset) begin
            vga_addr <= 19'd0;
        end else if (h_cnt == 10'd0 && v_cnt == 10'd0) begin
            vga_addr <= 19'd0;
        end else if (video_on) begin
            vga_addr <= vga_addr + 19'd1;
        end
    end

    // Address multiplexer for the SRAM read cycle
    assign active_vga_addr = ((mode == 8'h01 || mode == 8'h02) && video_on) ? text_sram_addr : vga_addr;

    reg [7:0] current_font_row_data;
    always @(posedge clk) begin
        current_font_row_data <= font_mem[{sram_data[6:0], char_line}];
    end

    reg [2:0] pixel_column_d;
    reg [7:0] pixel_data_d;
    reg [7:0] bg_color_d;
    reg text_mode_d;
    reg cursor_d;
    reg video_valid_d = 1'b0;

    always @(posedge clk) begin
        pixel_column_d <= h_cnt[2:0];
        pixel_data_d <= sram_data;
        bg_color_d <= reg_bg_color;
        text_mode_d <= mode == 8'h01 || mode == 8'h02;
        cursor_d <= text_sram_addr == cursor_addr && char_line == 3'd7 &&
                    (mode == 8'h01 || cursor_visible_blink);
        video_valid_d <= !reset && video_on && !clear_busy && mode != 8'h0F;
    end

    // At a 25 MHz pixel clock, toggle every quarter second for a 2 Hz blink.
    localparam [22:0] BLINK_HALF_PERIOD = 23'd6250000;
    reg [22:0] blink_cnt = 23'd0;
    reg cursor_visible_blink = 1'b1;

    always @(posedge clk) begin
        if (reset) begin
            blink_cnt <= 23'd0;
            cursor_visible_blink <= 1'b1;
        end else if (blink_cnt == BLINK_HALF_PERIOD - 1'b1) begin
            blink_cnt <= 23'd0;
            cursor_visible_blink <= !cursor_visible_blink;
        end else begin
            blink_cnt <= blink_cnt + 23'd1;
        end
    end

    // VGA Pixel Generator (RGB logic)
    always @(posedge clk) begin
        if (!reset && video_valid_d) begin
            if (text_mode_d) begin
                // TEXT MODE (01 & 02): Render glyphs and an underline cursor.
                if (cursor_d || current_font_row_data[7 - pixel_column_d]) begin
                    red   <= 3'b111;
                    green <= 3'b111;
                    blue  <= 3'b111;
                end else begin
                    red   <= bg_color_d[7:5];
                    green <= bg_color_d[4:2];
                    blue  <= {bg_color_d[1:0], 1'b0};
                end
            end else begin
                // GRAPHICS MODE
                if (pixel_data_d == 8'h00) begin
                    red   <= bg_color_d[7:5];
                    green <= bg_color_d[4:2];
                    blue  <= {bg_color_d[1:0], 1'b0};
                end else begin
                    red   <= pixel_data_d[7:5];
                    green <= pixel_data_d[4:2];
                    blue  <= {pixel_data_d[1:0], 1'b0};
                end
            end
        end else begin
            red   <= 3'b000;
            green <= 3'b000;
            blue  <= 3'b000;
        end
    end

endmodule
