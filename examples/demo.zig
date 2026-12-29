const std = @import("std");
const abi = @import("abitype");

pub fn main() !void {
    const allocator = std.heap.page_allocator;
    var event = try abi.parseAbiItem(allocator, "event Sent(address indexed from, uint value)");
    defer event.deinit();
    const inputs = event.value.inputs.?;
    std.debug.print("{s} indexed={s} amount={s}\n", .{
        event.value.name.?,
        inputs[0].name.?,
        inputs[1].type,
    });
}
