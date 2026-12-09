pub fn main() !void {
    @setEvalBranchQuota(10_000);
    _ = pin_config.apply();
    blink_led(1, 300); // Show the user that the keyboard has actually booted up.

    // Mandatory
    comptime var config = zigmkay.loops.GetUnibodyConfigType(&rollercole_shared_keymap.dimensions){
        .config = .{
            .keymap = &rollercole_shared_keymap.keymap,
            .custom_functions = &rollercole_shared_keymap.custom_functions,
            .side_definition = &rollercole_shared_keymap.sides,
            .combos = rollercole_shared_keymap.combos[0..],
            .scanner_settings = &.{
                .matrix = .{
                    .debounce = .{ .ms = 50 },
                    .pins_to_keys_mapping = &pin_mappings,
                    .pin_cols = pin_cols[0..],
                    .pin_rows = pin_rows[0..],
                    .direction = .col2row,
                },
            },
        },
    };

    // Optionals
    comptime var runner = config.build();
    runner.run_unibody() catch {
        blink_led(10000000, 500); // in case of an error, let the keyboard start blinking
    };
}

pub fn blink_led(blink_count: u32, interval_ms: u32) void {
    var counter = blink_count;
    while (counter > 0) : (counter -= 1) {
        p.led.put(1);
        time.sleep_us(interval_ms * 1000);
        p.led.put(0);
        time.sleep_us(interval_ms * 1000);
    }
}
