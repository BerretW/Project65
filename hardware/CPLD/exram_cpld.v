module exram_cpld (
    input  wire [15:0] A,
    inout  wire [7:0]  D,
    output wire [16:0] AA,
    inout  wire [7:0]  RD,
    input  wire        PHI2,
    input  wire        RW,
    input  wire        RESET_N,
    input  wire        MEMR,
    input  wire        MEMW,
    output wire        R_CS,
    output wire        R_R,
    output wire        R_W
);

    reg [4:0] bank;
    wire cpu_read;
    wire cpu_write;
    wire window_sel;
    wire bank_sel;
    reg  read_q;
    reg  write_q;
    reg  [13:0] addr_q;

    // MEMR/MEMW are already derived from PHI2 and RW in the board decoder.
    // RW and PHI2 are the unambiguous clocked memory-cycle inputs here.
    assign window_sel = (A[15:14] == 2'b10);
    assign bank_sel = (A[15:5] == 11'b1100_0000_100); // $C080-$C09F

    // PHI2 on the slot is the delayed PHI2O, so A and RW may already be changing
    // while it is still high. Requiring the select sampled at the rising edge
    // stops an address transition from looking like an access to the window.
    assign cpu_read = PHI2 && read_q && window_sel && RW;
    assign cpu_write = PHI2 && write_q && window_sel && !RW;

    assign R_CS = (cpu_read || cpu_write) ? 1'b0 : 1'b1;
    assign R_R = cpu_read ? 1'b0 : 1'b1;
    assign R_W = cpu_write ? 1'b0 : 1'b1;

    assign AA[13:0] = addr_q;
    assign AA[16:14] = bank[2:0];

    assign D = cpu_read ? RD : 8'bz;
    assign RD = cpu_write ? D : 8'bz;

    always @(posedge PHI2 or negedge RESET_N) begin
        if (!RESET_N) begin
            bank <= 5'd0;
            read_q <= 1'b0;
            write_q <= 1'b0;
            addr_q <= 14'd0;
        end else begin
            read_q <= window_sel && RW;
            write_q <= window_sel && !RW;
            addr_q <= A[13:0];
            if (bank_sel && !RW)
                bank <= A[4:0];
        end
    end

endmodule
