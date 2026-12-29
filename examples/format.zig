//! Read one bounded JSON ABI. Write nothing unless every declaration can
//! be represented in human-readable notation.
const std = @import("std");
const abi = @import("abitype");

fn format(a: std.mem.Allocator, io: std.Io) ![]u8 {
    var buf: [4096]u8 = undefined;
    var input = std.Io.File.stdin().readerStreaming(io, &buf);
    const bytes = try input.interface.allocRemaining(a, .limited(abi.Limits.bytes));

    // Bound the recursive struct decoder before it sees a components tree.
    // One ABI and one item, then an array and an object per parameter level.
    var scanner = std.json.Scanner.initCompleteInput(a, bytes);
    defer scanner.deinit();
    var depth: usize = 0;
    while (true) switch (try scanner.next()) {
        .object_begin, .array_begin => {
            depth += 1;
            if (depth > 2 + 2 * abi.Limits.depth) return error.LimitExceeded;
        },
        .object_end, .array_end => depth -= 1,
        .end_of_document => break,
        else => {},
    };
    const items = try std.json.parseFromSliceLeaky([]const abi.Item, a, bytes, .{});
    var signatures = try abi.formatAbi(a, items);
    defer signatures.deinit();
    return signatures.toJson(a);
}

pub fn main(init: std.process.Init) !u8 {
    const a = init.arena.allocator();
    if ((try init.minimal.args.toSlice(a)).len != 1) {
        std.debug.print("usage: abitype-format < abi.json\n", .{});
        return 2;
    }
    const bytes = format(a, init.io) catch |err| {
        std.debug.print("{s}\n", .{@errorName(err)});
        return 2;
    };
    const out = std.Io.File.stdout();
    try out.writeStreamingAll(init.io, bytes);
    try out.writeStreamingAll(init.io, "\n");
    return 0;
}
