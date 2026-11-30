const std = @import("std");
const hk = @import("zigmkay").usb_housekeeping;

const Reg = struct {
    value: u32 = 0xdead_beef,
    pub fn write_raw(self: *Reg, v: u32) void {
        self.value = v;
    }
};

const pool_size = 3712;
const per_configuration = 8 * 64; // 4 HID interfaces with an IN and OUT endpoint

// Stands in for MicroZig's endpoint_alloc, which asserts when the pool runs out.
fn allocConfiguration(data_buffer: *[]u8) !void {
    for (0..8) |_| {
        if (data_buffer.len < 64) return error.OutOfEndpointBuffers;
        data_buffer.* = data_buffer.*[64..];
    }
}

test "repeated bus resets do not exhaust the endpoint buffer pool" {
    var pool: [pool_size]u8 = undefined;
    const initial: []u8 = &pool;
    var data_buffer: []u8 = initial;
    var endpoint_control: [30]Reg = @splat(.{});
    var buffer_control: [32]Reg = @splat(.{});
    var buff_status: u32 = 0;

    try allocConfiguration(&data_buffer);
    for (0..10) |_| {
        hk.resetNonControlEndpoints(&endpoint_control, &buffer_control, &buff_status, &data_buffer, initial);
        try std.testing.expectEqual(pool_size, data_buffer.len);
        try allocConfiguration(&data_buffer);
        try std.testing.expectEqual(pool_size - per_configuration, data_buffer.len);
    }
}

test "without the reset the pool runs out on the 8th configuration" {
    var pool: [pool_size]u8 = undefined;
    var data_buffer: []u8 = &pool;
    for (0..7) |_| try allocConfiguration(&data_buffer);
    try std.testing.expectError(error.OutOfEndpointBuffers, allocConfiguration(&data_buffer));
}

test "bus reset clears non-control endpoints and keeps EP0" {
    var pool: [pool_size]u8 = undefined;
    var data_buffer: []u8 = &pool;
    var endpoint_control: [30]Reg = @splat(.{});
    var buffer_control: [32]Reg = @splat(.{});
    var buff_status: u32 = 0;

    hk.resetNonControlEndpoints(&endpoint_control, &buffer_control, &buff_status, &data_buffer, @as([]u8, &pool));

    for (endpoint_control) |r| try std.testing.expectEqual(0, r.value);
    for (buffer_control[2..]) |r| try std.testing.expectEqual(0, r.value);
    // EP0 IN and OUT are not touched
    try std.testing.expectEqual(0xdead_beef, buffer_control[0].value);
    try std.testing.expectEqual(0xdead_beef, buffer_control[1].value);
    try std.testing.expectEqual(0xffff_fffc, buff_status);
}

const FakeInterface = struct {
    reads: u32 = 0,
    pub fn receive_report(self: *FakeInterface) ?u8 {
        self.reads += 1;
        return null;
    }
};

test "unused OUT endpoints are drained and RawHID is left for the companion" {
    var drivers = struct {
        keyboard: FakeInterface = .{},
        consumer: FakeInterface = .{},
        mouse: FakeInterface = .{},
        rawhid: FakeInterface = .{},
    }{};

    hk.drainUnusedOutReports(&drivers);

    try std.testing.expectEqual(1, drivers.keyboard.reads);
    try std.testing.expectEqual(1, drivers.consumer.reads);
    try std.testing.expectEqual(1, drivers.mouse.reads);
    try std.testing.expectEqual(0, drivers.rawhid.reads);
}
