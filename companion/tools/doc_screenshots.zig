//! Converts native screenshots of the app's fixtures into the PNG files the
//! documentation shows. `zig build doc-screenshots -Ddesktop` renders the
//! fixtures first, then runs this with:
//!
//!     <bmp path>=<png path>@<width>x<height>...
//!
//! It reads uncompressed 24- or 32-bit BMP files, the format SDL saves, and
//! shrinks each to its size by averaging the pixels it covers. Rendering on
//! a high-density display (2x on a Retina Mac) and shrinking gives smoother
//! text than rendering at the documented size.
const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    if (args.len < 2) {
        std.debug.print("usage: doc-screenshots <bmp path>=<png path>@<width>x<height>...\n", .{});
        return error.Usage;
    }
    const cwd: std.Io.Dir = .cwd();
    for (args[1..]) |arg| {
        const shot = try parseShot(arg);
        const bmp = try cwd.readFileAlloc(io, shot.bmp, a, .limited(64 << 20));
        const image = shrink(a, try decodeBmp(a, bmp), shot.width, shot.height) catch |err| {
            if (err == error.SourceTooSmall)
                std.debug.print("{s} is smaller than {d}x{d}; render it on a high-density display\n", .{ shot.bmp, shot.width, shot.height });
            return err;
        };
        if (std.fs.path.dirname(shot.png)) |dir| try cwd.createDirPath(io, dir);
        try cwd.writeFile(io, .{ .sub_path = shot.png, .data = try encodePng(init.gpa, a, image) });
        std.debug.print("{s} -> {s}\n", .{ shot.bmp, shot.png });
    }
}

const Shot = struct {
    bmp: []const u8,
    png: []const u8,
    width: u32,
    height: u32,
};

fn parseShot(arg: []const u8) !Shot {
    const eq = std.mem.indexOfScalar(u8, arg, '=') orelse return error.Usage;
    const at = std.mem.lastIndexOfScalar(u8, arg, '@') orelse return error.Usage;
    if (at < eq) return error.Usage;
    const size = arg[at + 1 ..];
    const x = std.mem.indexOfScalar(u8, size, 'x') orelse return error.Usage;
    const width = try std.fmt.parseInt(u32, size[0..x], 10);
    const height = try std.fmt.parseInt(u32, size[x + 1 ..], 10);
    if (width == 0 or height == 0) return error.Usage;
    return .{ .bmp = arg[0..eq], .png = arg[eq + 1 .. at], .width = width, .height = height };
}

/// Top-down rows of RGB pixels.
const Image = struct {
    width: u32,
    height: u32,
    rgb: []const u8,
};

/// Shrinks `image` to `width` x `height`. Each output pixel is the average of
/// the source area it covers, weighted by how much of each source pixel lies
/// inside it; rows and columns are averaged one after the other.
fn shrink(a: std.mem.Allocator, image: Image, width: u32, height: u32) !Image {
    if (image.width == width and image.height == height) return image;
    if (width > image.width or height > image.height) return error.SourceTooSmall;
    // Columns first: `wide` has the new width and the old height.
    const wide = try a.alloc(f32, @as(usize, width) * image.height * 3);
    for (0..image.height) |y| {
        const row = image.rgb[y * image.width * 3 ..][0 .. image.width * 3];
        for (0..width) |x| {
            var sum: [3]f32 = @splat(0);
            var span = Span.init(x, width, image.width);
            while (span.next()) |part| for (0..3) |c| {
                sum[c] += @as(f32, @floatFromInt(row[part.index * 3 + c])) * part.weight;
            };
            for (0..3) |c| wide[(y * width + x) * 3 + c] = sum[c] / span.length;
        }
    }
    const rgb = try a.alloc(u8, @as(usize, width) * height * 3);
    for (0..height) |y| for (0..width) |x| {
        var sum: [3]f32 = @splat(0);
        var span = Span.init(y, height, image.height);
        while (span.next()) |part| for (0..3) |c| {
            sum[c] += wide[(part.index * width + x) * 3 + c] * part.weight;
        };
        for (0..3) |c| rgb[(y * width + x) * 3 + c] = @intFromFloat(@round(std.math.clamp(sum[c] / span.length, 0, 255)));
    };
    return .{ .width = width, .height = height, .rgb = rgb };
}

/// The source pixels output pixel `out` of `out_len` covers along one axis
/// of `in_len` pixels, each with the part of it that lies inside.
const Span = struct {
    start: f32,
    end: f32,
    length: f32,
    index: usize,

    fn init(out: usize, out_len: u32, in_len: u32) Span {
        const scale = @as(f32, @floatFromInt(in_len)) / @as(f32, @floatFromInt(out_len));
        const start = @as(f32, @floatFromInt(out)) * scale;
        const end = @min(start + scale, @as(f32, @floatFromInt(in_len)));
        return .{ .start = start, .end = end, .length = end - start, .index = @intFromFloat(@floor(start)) };
    }

    fn next(self: *Span) ?struct { index: usize, weight: f32 } {
        const left = @as(f32, @floatFromInt(self.index));
        if (left >= self.end) return null;
        const weight = @min(self.end, left + 1) - @max(self.start, left);
        defer self.index += 1;
        return .{ .index = self.index, .weight = weight };
    }
};

fn decodeBmp(a: std.mem.Allocator, bytes: []const u8) !Image {
    if (bytes.len < 54 or !std.mem.eql(u8, bytes[0..2], "BM")) return error.NotBmp;
    const offset = std.mem.readInt(u32, bytes[10..14], .little);
    const raw_width = std.mem.readInt(i32, bytes[18..22], .little);
    const raw_height = std.mem.readInt(i32, bytes[22..26], .little);
    const bpp = std.mem.readInt(u16, bytes[28..30], .little);
    const compression = std.mem.readInt(u32, bytes[30..34], .little);
    if (raw_width <= 0 or raw_height == 0) return error.BadBmpSize;
    if (bpp != 24 and bpp != 32) return error.UnsupportedBmpDepth;
    // 0 is plain BGR(X); 3 (bit fields) is what SDL writes for 32-bit BGRA.
    if (compression != 0 and compression != 3) return error.UnsupportedBmpCompression;
    const width: u32 = @intCast(raw_width);
    const height: u32 = @intCast(@abs(raw_height));
    const bottom_up = raw_height > 0;
    const step: usize = bpp / 8;
    const stride = (width * step + 3) & ~@as(usize, 3);
    if (offset + stride * height > bytes.len) return error.TruncatedBmp;

    const rgb = try a.alloc(u8, @as(usize, width) * height * 3);
    for (0..height) |y| {
        const src_y = if (bottom_up) height - 1 - y else y;
        const row = bytes[offset + src_y * stride ..][0 .. width * step];
        const out = rgb[y * width * 3 ..][0 .. width * 3];
        for (0..width) |x| {
            const px = row[x * step ..][0..3];
            out[x * 3 ..][0..3].* = .{ px[2], px[1], px[0] };
        }
    }
    return .{ .width = width, .height = height, .rgb = rgb };
}

/// An 8-bit RGB PNG; every row takes the filter with the smallest sum of
/// absolute values, the usual heuristic.
fn encodePng(gpa: std.mem.Allocator, a: std.mem.Allocator, image: Image) ![]const u8 {
    const row_len = @as(usize, image.width) * 3;
    var compressed = try std.Io.Writer.Allocating.initCapacity(gpa, 1 << 20);
    defer compressed.deinit();
    var history: [std.compress.flate.max_window_len]u8 = undefined;
    var zlib = try std.compress.flate.Compress.init(&compressed.writer, &history, .zlib, .best);

    const zero = try a.alloc(u8, row_len);
    @memset(zero, 0);
    var candidates: [5][]u8 = undefined;
    for (&candidates) |*c| c.* = try a.alloc(u8, row_len);
    for (0..image.height) |y| {
        const cur = image.rgb[y * row_len ..][0..row_len];
        const prev = if (y == 0) zero else image.rgb[(y - 1) * row_len ..][0..row_len];
        var best: u8 = 0;
        var best_sum: u64 = std.math.maxInt(u64);
        for (&candidates, 0..) |out, f| {
            var sum: u64 = 0;
            for (0..row_len) |i| {
                const left: u8 = if (i >= 3) cur[i - 3] else 0;
                const up = prev[i];
                const up_left: u8 = if (i >= 3) prev[i - 3] else 0;
                const predicted: u8 = switch (f) {
                    0 => 0,
                    1 => left,
                    2 => up,
                    3 => @intCast((@as(u16, left) + up) / 2),
                    else => paeth(left, up, up_left),
                };
                const v = cur[i] -% predicted;
                out[i] = v;
                sum += @min(v, 256 - @as(u16, v));
            }
            if (sum < best_sum) {
                best_sum = sum;
                best = @intCast(f);
            }
        }
        try zlib.writer.writeByte(best);
        try zlib.writer.writeAll(candidates[best]);
    }
    try zlib.finish();

    var png: std.Io.Writer.Allocating = .init(a);
    const out = &png.writer;
    try out.writeAll("\x89PNG\r\n\x1a\n");
    var header: [13]u8 = .{ 0, 0, 0, 0, 0, 0, 0, 0, 8, 2, 0, 0, 0 };
    std.mem.writeInt(u32, header[0..4], image.width, .big);
    std.mem.writeInt(u32, header[4..8], image.height, .big);
    try chunk(out, "IHDR", &header);
    try chunk(out, "IDAT", compressed.written());
    try chunk(out, "IEND", "");
    return png.written();
}

fn paeth(a: u8, b: u8, c: u8) u8 {
    const p = @as(i16, a) + b - c;
    const pa = @abs(p - a);
    const pb = @abs(p - b);
    const pc = @abs(p - c);
    if (pa <= pb and pa <= pc) return a;
    if (pb <= pc) return b;
    return c;
}

fn chunk(out: *std.Io.Writer, kind: *const [4]u8, bytes: []const u8) !void {
    var crc = std.hash.Crc32.init();
    crc.update(kind);
    crc.update(bytes);
    try out.writeInt(u32, @intCast(bytes.len), .big);
    try out.writeAll(kind);
    try out.writeAll(bytes);
    try out.writeInt(u32, crc.final(), .big);
}

test "a shot names its BMP, its PNG and its size" {
    const t = std.testing;
    const shot = try parseShot(".zig-cache/editor-status/6.bmp=../assets/screenshots/editor.png@1600x1111");
    try t.expectEqualStrings(".zig-cache/editor-status/6.bmp", shot.bmp);
    try t.expectEqualStrings("../assets/screenshots/editor.png", shot.png);
    try t.expectEqual(@as(u32, 1600), shot.width);
    try t.expectEqual(@as(u32, 1111), shot.height);
    try t.expectError(error.Usage, parseShot("a.bmp=b.png"));
    try t.expectError(error.Usage, parseShot("a.bmp=b.png@0x5"));
}

test "shrinking averages the source pixels each output pixel covers" {
    const t = std.testing;
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Half size: each output pixel averages a 2x2 block.
    const halved = try shrink(a, .{ .width = 4, .height = 2, .rgb = &.{
        0,   0,   0,   255, 255, 255, 10, 20, 30, 10, 20, 30,
        255, 255, 255, 0,   0,   0,   30, 40, 50, 30, 40, 50,
    } }, 2, 1);
    try t.expectEqualSlices(u8, &.{ 128, 128, 128, 20, 30, 40 }, halved.rgb);
    // 3 to 2 pixels: the middle source pixel is split between both.
    const thirds = try shrink(a, .{ .width = 3, .height = 1, .rgb = &.{ 0, 0, 0, 90, 90, 90, 180, 180, 180 } }, 2, 1);
    try t.expectEqualSlices(u8, &.{ 30, 30, 30, 150, 150, 150 }, thirds.rgb);
    // The same size passes through; a larger one is refused.
    const same: Image = .{ .width = 1, .height = 1, .rgb = &.{ 1, 2, 3 } };
    try t.expectEqual(same.rgb.ptr, (try shrink(a, same, 1, 1)).rgb.ptr);
    try t.expectError(error.SourceTooSmall, shrink(a, same, 2, 1));
}
