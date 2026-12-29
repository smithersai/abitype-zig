//! Parse human-readable Ethereum ABI declarations into structured data.
//! Each Parsed value owns its inputs, names, types and component lists.
const std = @import("std");
const syntax = @import("parser.zig");
const Allocator = std.mem.Allocator;
const Text = []const u8;

pub const Limits = struct {
    pub const bytes = 1024 * 1024;
    pub const declarations = 4096;
    pub const parameters = 16384;
    pub const depth = 32;
    pub const expansion_bytes = 8 * bytes;
};

pub const Parameter = struct {
    type: Text,
    name: ?Text = null,
    indexed: ?bool = null,
    components: ?[]const Parameter = null,
};

pub const Item = struct {
    name: ?Text = null,
    type: Text,
    stateMutability: ?Text = null,
    inputs: ?[]const Parameter = null,
    outputs: ?[]const Parameter = null,
};

/// A single allocation lifetime for a complete tree. Deinitialize exactly once.
pub fn Parsed(comptime T: type) type {
    return struct {
        arena: std.heap.ArenaAllocator,
        value: T,

        pub fn deinit(self: *@This()) void {
            self.arena.deinit();
            self.* = undefined;
        }

        /// Omit absent fields. The caller owns this separate JSON allocation.
        pub fn toJson(self: *const @This(), a: Allocator) ![]u8 {
            return std.json.Stringify.valueAlloc(a, self.value, .{ .emit_null_optional_fields = false });
        }
    };
}

/// Preserve declaration order and overloads. Expand named struct definitions
/// into tuples, without adding the struct definitions to the returned ABI.
pub fn parseAbi(a: Allocator, declarations: []const Text) !Parsed([]const Item) {
    var arena = std.heap.ArenaAllocator.init(a);
    errdefer arena.deinit();
    var doc = syntax.Document{ .a = arena.allocator() };
    const items = try doc.parse(declarations);
    return .{ .arena = arena, .value = items };
}

/// Parse one function, error, event, constructor, receive or fallback.
pub fn parseAbiItem(a: Allocator, source: Text) !Parsed(Item) {
    var parsed = try parseAbi(a, &.{source});
    errdefer parsed.deinit();
    if (parsed.value.len != 1) return error.ExpectedItem;
    return .{ .arena = parsed.arena, .value = parsed.value[0] };
}

/// Parse a comma-separated list of parameters, with no enclosing parentheses.
pub fn parseAbiParameters(a: Allocator, source: Text) !Parsed([]const Parameter) {
    var arena = std.heap.ArenaAllocator.init(a);
    errdefer arena.deinit();
    var doc = syntax.Document{ .a = arena.allocator() };
    const params = try doc.parameters(source);
    return .{ .arena = arena, .value = params };
}

/// Parse a single parameter, including indexed parameters and tuples.
pub fn parseAbiParameter(a: Allocator, source: Text) !Parsed(Parameter) {
    if (source.len > Limits.bytes) return error.LimitExceeded;
    if (source.len == 0 or std.ascii.isWhitespace(source[0]) or std.ascii.isWhitespace(source[source.len - 1]) or source[source.len - 1] == ',') return error.ExpectedParameter;
    var parsed = try parseAbiParameters(a, source);
    errdefer parsed.deinit();
    if (parsed.value.len != 1) return error.ExpectedParameter;
    return .{ .arena = parsed.arena, .value = parsed.value[0] };
}

test {
    _ = @import("tests.zig");
}
