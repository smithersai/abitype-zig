const std = @import("std");
const api = @import("abitype");
const Case = struct {
    op: enum { parseAbi, parseAbiItem, parseAbiParameter, parseAbiParameters },
    inputs: []const []const u8,
};

fn output(a: std.mem.Allocator, c: Case) ![]u8 {
    switch (c.op) {
        inline else => |op| {
            const parse = @field(api, @tagName(op));
            var parsed = try parse(a, if (op == .parseAbi) c.inputs else c.inputs[0]);
            defer parsed.deinit();
            return parsed.toJson(a);
        },
    }
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    var buf: [4096]u8 = undefined;
    var in = std.Io.File.stdin().readerStreaming(init.io, &buf);
    const payload = try in.interface.allocRemaining(a, .limited(16 << 20));
    const inputs = try std.json.parseFromSliceLeaky([]const Case, a, payload, .{});
    var out_buf: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &out_buf);
    const w = &out.interface;
    try w.writeByte('[');
    for (inputs, 0..) |c, i| {
        if (i > 0) try w.writeByte(',');
        const json = output(std.heap.page_allocator, c) catch |err| switch (err) {
            error.OutOfMemory, error.LimitExceeded => return err,
            else => {
                try w.writeAll("null");
                continue;
            },
        };
        defer std.heap.page_allocator.free(json);
        try w.writeAll(json);
    }
    try w.writeByte(']');
    try w.flush();
}
