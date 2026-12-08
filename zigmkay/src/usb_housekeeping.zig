//! USB housekeeping that works around gaps in MicroZig's RP2040 USB driver.
//! It is duck-typed over the register and driver types so it does not depend on
//! `microzig` and can be tested on the host.

/// Bits 2..31 of BUFF_STATUS: every endpoint except EP0 IN/OUT.
pub const non_control_buff_status_mask: u32 = 0xffff_fffc;

/// Restores the non-control USB state after a bus reset.
///
/// The RP2040 does not clear DPRAM on a bus reset and MicroZig does not either, so
/// without this a reset of an already configured device (host reboot, port reset)
/// leaves endpoints enabled and armed, and each `SET_CONFIGURATION` bump-allocates
/// more of the endpoint buffer pool without ever freeing it. Both end in a hung
/// keyboard under `ReleaseSafe`.
///
/// EP0 is left alone: MicroZig arms EP0 OUT once in `init()` and never again.
///
/// - `endpoint_control`: EP1..EP15 IN/OUT control registers (30 entries)
/// - `buffer_control`: EP0..EP15 IN/OUT buffer control registers (32 entries)
/// - `buff_status`: pointer to the write-one-to-clear BUFF_STATUS register
/// - `data_buffer`: pointer to the driver's remaining endpoint buffer pool
/// - `initial_data_buffer`: the pool as it was right after `init()`
pub fn resetNonControlEndpoints(
    endpoint_control: anytype,
    buffer_control: anytype,
    buff_status: anytype,
    data_buffer: anytype,
    initial_data_buffer: anytype,
) void {
    for (endpoint_control) |*ec| ec.write_raw(0);
    for (buffer_control[2..]) |*bc| bc.write_raw(0);
    // After zeroing, so an armed endpoint cannot complete and set a bit again.
    buff_status.* = non_control_buff_status_mask;
    data_buffer.* = initial_data_buffer;
}

/// Reads and discards host-to-device reports on the HID interfaces that have an OUT
/// endpoint but no consumer (keyboard LEDs, consumer, mouse). Reading re-arms the
/// endpoint; otherwise it NAKs forever after the first report and the host times
/// out on suspend. RawHID is left alone for the companion session.
pub fn drainUnusedOutReports(drivers: anytype) void {
    _ = drivers.keyboard.receive_report();
    _ = drivers.consumer.receive_report();
    _ = drivers.mouse.receive_report();
}
