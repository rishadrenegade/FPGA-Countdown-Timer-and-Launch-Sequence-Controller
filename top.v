`timescale 1ns / 1ps

module capstone_fpga(
    input sysclk,       // 12 MHz System Clock provided by the Cmod A7 board
    input btn0,         // Launch/Reset Button (Used to abort or return to idle)
    input btn1,         // Start Button (Initiates the countdown sequence)
    output reg led,     // Single LED to indicate the final "Launch" state
    output reg [6:0] seg // 7-Segment display outputs (Bits 0-6 map to Segments A-G)
    );

    // =========================================================================
    // 1. CLOCK DIVIDERS
    // =========================================================================
    
    // 100ms Tick Generator
    // The Cmod A7 runs at 12 MHz (12,000,000 clock cycles per second).
    // To get a 100ms (0.1s) delay, we need 12,000,000 * 0.1 = 1,200,000 cycles.
    // We count from 0 to 1,199,999 to achieve exactly 1,200,000 cycles.
    reg [20:0] clk_div;
    reg tick_100ms;
    
    always @(posedge sysclk) begin
        if (clk_div >= 1199999) begin
            clk_div <= 0;           // Reset the counter
            tick_100ms <= 1;        // Pulse high for exactly one clock cycle
        end else begin
            clk_div <= clk_div + 1; // Increment counter
            tick_100ms <= 0;        // Keep pulse low
        end
    end

    // 1-Second Tick Generator
    // This uses the 100ms tick to generate a full 1-second tick.
    // It counts ten 100ms intervals (0 through 9) to make 1 second.
    reg [3:0] div_1s_counter; 
    reg tick_1s;
    
    always @(posedge sysclk) begin
        if (tick_100ms) begin                   // Only evaluate when the 100ms tick fires
            if (div_1s_counter >= 9) begin
                div_1s_counter <= 0;            // Reset after 10 ticks
                tick_1s <= 1;                   // Pulse high for one sysclk cycle
            end else begin
                div_1s_counter <= div_1s_counter + 1;
                tick_1s <= 0;
            end
        end else begin
            tick_1s <= 0;                       // Ensure it only stays high for one clock cycle
        end
    end

    // =========================================================================
    // 2. SHARED VARIABLES & STATE DEFINITIONS
    // =========================================================================

    // Cross-domain variables to pass information between the two state machines
    reg counting;               // Boolean flag: 0 = system idle/stopped, 1 = actively counting down
    reg signed [4:0] count;     // Signed integer to hold the current display value (9 down to 0)

    // Controller Finite State Machine (FSM) Encodings
    localparam CT_INIT   = 0,   // Idle state, waiting for start
               CT_COUNT  = 1,   // Active countdown state
               CT_LAUNCH = 2;   // Final state, countdown complete
               
    // CountDown Finite State Machine (FSM) Encodings
    localparam CD_INIT   = 0,   // Reset state, holding at 9
               CD_COUNT  = 1,   // Actively decrementing every second
               CD_END    = 2;   // Holding at 0

    reg [1:0] CT_state = CT_INIT; // Initialize Controller FSM
    reg [1:0] CD_state = CD_INIT; // Initialize CountDown FSM

    // =========================================================================
    // 3. CONTROLLER STATE MACHINE
    // =========================================================================
    // This block handles the high-level system logic (Start, Abort, Launch).
    // Evaluated every 100ms to allow for human reaction times (simple debouncing).
    
    always @(posedge sysclk) begin
        if (tick_100ms) begin
            
            // --- State Transition Logic ---
            case (CT_state)
                CT_INIT: begin
                    if (btn1) CT_state <= CT_COUNT;     // Pressing btn1 starts the sequence
                end
                CT_COUNT: begin
                    if (btn0) CT_state <= CT_INIT;      // Pressing btn0 acts as an emergency abort
                    else if (count <= 0) begin          // Automatically transition to launch when counter hits 0
                        CT_state <= CT_LAUNCH;
                    end
                end
                CT_LAUNCH: begin
                    if (btn0) CT_state <= CT_INIT;      // Pressing btn0 resets the system for another launch
                end
            endcase

            // --- State Output Actions ---
            case (CT_state)
                CT_INIT: begin
                    counting <= 0;  // Tell the countdown FSM to halt
                    led <= 0;       // Ensure launch LED is off
                end
                CT_COUNT: begin
                    counting <= 1;  // Tell the countdown FSM it is authorized to count
                    // LED retains its previous state (off)
                end
                CT_LAUNCH: begin
                    counting <= 0;  // Stop counting logic
                    led <= 1;       // Illuminate the launch LED!
                end
            endcase
        end
    end

    // =========================================================================
    // 4. COUNTDOWN STATE MACHINE
    // =========================================================================
    // This block handles the actual decrementation of the integer variable.
    // Driven by the 1-second tick so the display changes at human-readable speed.
    
    always @(posedge sysclk) begin
        if (tick_1s) begin
            
            // --- State Transition Logic ---
            case (CD_state)
                CD_INIT: begin
                    if (counting) CD_state <= CD_COUNT; // Move to count state if authorized by Controller FSM
                end
                CD_COUNT: begin
                    // Move to end state if the controller revokes counting authorization OR we hit 0
                    if (!counting || count <= 0) 
                        CD_state <= CD_END;
                end
                CD_END: begin
                    CD_state <= CD_INIT; // Automatic return to init (will hold there until 'counting' is true)
                end
            endcase

            // --- State Output Actions ---
            case (CD_state)
                CD_INIT:  count <= 9;                   // Reset digit back to 9
                CD_COUNT: begin
                    if (count > 0) count <= count - 1;  // Decrement by 1 every second
                end
                CD_END:   count <= 0;                   // Lock the display at 0
            endcase
            
        end else if (tick_100ms && CT_state == CT_INIT) begin
             // Urgent Asynchronous-style Reset: 
             // If the Controller FSM gets reset (e.g., btn0 pressed), immediately 
             // override the 1-second clock and reset the countdown variables.
             count <= 9;
             CD_state <= CD_INIT;
        end
    end

    // =========================================================================
    // 5. SEVEN SEGMENT DECODER
    // =========================================================================
    // Combinational logic block that maps the integer `count` to the physical 
    // pins on the 7-segment display. 
    // Note: The logic maps bits [7:1] to segments [6:0] (G through A). Bit 0 is ignored.
    
    reg [7:0] seg_code;
    
    always @(*) begin
        case (count)
            // Bit mapping: 8'b7654_3210
            // Bits 7->1 map to Segments G->A. 
            0: seg_code = 8'h7E; // 0111_1110 -> Displays '0'
            1: seg_code = 8'h0C; // 0000_1100 -> Displays '1'
            2: seg_code = 8'hB6; // 1011_0110 -> Displays '2'
            3: seg_code = 8'h9E; // 1001_1110 -> Displays '3'
            4: seg_code = 8'hCC; // 1100_1100 -> Displays '4'
            5: seg_code = 8'hDA; // 1101_1010 -> Displays '5'
            6: seg_code = 8'hFA; // 1111_1010 -> Displays '6'
            7: seg_code = 8'h0E; // 0000_1110 -> Displays '7'
            8: seg_code = 8'hFE; // 1111_1110 -> Displays '8'
            9: seg_code = 8'hCE; // 1100_1110 -> Displays '9'
            default: seg_code = 8'h00; // Blank display as a safe default
        endcase
        
        // Hard-wire the generated hex code to the physical output pins
        seg[0] = seg_code[1]; // Segment A
        seg[1] = seg_code[2]; // Segment B
        seg[2] = seg_code[3]; // Segment C
        seg[3] = seg_code[4]; // Segment D
        seg[4] = seg_code[5]; // Segment E
        seg[5] = seg_code[6]; // Segment F
        seg[6] = seg_code[7]; // Segment G
    end

endmodule