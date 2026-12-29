//! Build signatures directly from ABI values. Never infer a declaration from
//! missing fields or turn an anonymous event into a named-topic event.
const std = @import("std");
const abi = @import("root.zig");
const syntax = @import("parser.zig");
const Allocator = std.mem.Allocator;
const Text = []const u8;
const Limits = abi.Limits;

const Error = Allocator.Error || error{
    LimitExceeded,
    InvalidIdentifier,
    InvalidType,
    InvalidModifier,
    InvalidItem,
    AnonymousEvent,
};

const Kind = enum { function, event, @"error", constructor, fallback, receive };
const Mutability = enum { pure, view, payable, nonpayable };

fn identifier(text: Text) Error!void {
    if (text.len == 0 or std.ascii.isDigit(text[0])) return error.InvalidIdentifier;
    for (text) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '$' and c != '_') return error.InvalidIdentifier;
    }
}

fn arraySuffix(text: Text) Error!void {
    var rest = text;
    while (rest.len > 0) {
        if (rest[0] != '[') return error.InvalidType;
        const end = std.mem.findScalar(u8, rest, ']') orelse return error.InvalidType;
        const size = rest[1..end];
        if (size.len != 0 and size[0] == '0') return error.InvalidType;
        for (size) |c| if (!std.ascii.isDigit(c)) return error.InvalidType;
        rest = rest[end + 1 ..];
    }
}

const Writer = struct {
    a: Allocator,
    bytes: std.ArrayList(u8) = .empty,
    remaining: usize = Limits.expansion_bytes,
    parameters: usize = 0,

    fn append(self: *Writer, s: Text) Error!void {
        if (s.len > self.remaining) return error.LimitExceeded;
        self.remaining -= s.len;
        try self.bytes.appendSlice(self.a, s);
    }

    fn parameter(self: *Writer, param: abi.Parameter, indexed: bool, depth: usize) Error!void {
        if (depth >= Limits.depth or self.parameters >= Limits.parameters) return error.LimitExceeded;
        self.parameters += 1;
        const split = std.mem.findScalar(u8, param.type, '[') orelse param.type.len;
        const base = param.type[0..split];
        const suffix = param.type[split..];
        try arraySuffix(suffix);
        if (std.mem.eql(u8, base, "tuple")) {
            const fields = param.components orelse return error.InvalidType;
            try self.list(fields, false, depth + 1);
        } else {
            if (param.components != null or syntax.elementary(base) == null) return error.InvalidType;
            // Formatting preserves the original spelling of int and uint.
            try self.append(base);
        }
        try self.append(suffix);
        if (param.indexed orelse false) {
            if (!indexed) return error.InvalidModifier;
            try self.append(" indexed");
        }
        if (param.name) |name| {
            if (name.len == 0) return;
            try identifier(name);
            try self.append(" ");
            try self.append(name);
        }
    }

    fn parametersOnly(self: *Writer, params: []const abi.Parameter, indexed: bool, depth: usize) Error!void {
        for (params, 0..) |param, i| {
            if (i > 0) try self.append(", ");
            try self.parameter(param, indexed, depth);
        }
    }

    fn list(self: *Writer, params: []const abi.Parameter, indexed: bool, depth: usize) Error!void {
        try self.append("(");
        try self.parametersOnly(params, indexed, depth);
        try self.append(")");
    }

    fn item(self: *Writer, value: abi.Item) Error!void {
        const kind = std.meta.stringToEnum(Kind, value.type) orelse return error.InvalidItem;
        if (kind == .event and (value.anonymous orelse false)) return error.AnonymousEvent;
        if (kind != .event and value.anonymous != null) return error.InvalidItem;
        if (kind != .function and value.outputs != null) return error.InvalidItem;
        const mutability = if (value.stateMutability) |state|
            std.meta.stringToEnum(Mutability, state) orelse return error.InvalidModifier
        else
            Mutability.nonpayable;
        switch (kind) {
            .function => {},
            .event, .@"error" => if (value.stateMutability != null) return error.InvalidModifier,
            .receive => if (mutability != .payable) return error.InvalidModifier,
            .constructor, .fallback => if (mutability == .view or mutability == .pure) return error.InvalidModifier,
        }

        // Older Solidity compilers also emit these redundant flags. Do not
        // infer mutability from them or silently discard conflicting data.
        if (value.constant) |constant| {
            if (kind != .function or value.stateMutability == null) return error.InvalidModifier;
            if (constant != (mutability == .view or mutability == .pure)) return error.InvalidModifier;
        }
        if (value.payable) |payable| {
            if (kind != .function and kind != .constructor and kind != .fallback) return error.InvalidModifier;
            if (value.stateMutability == null or payable != (mutability == .payable)) return error.InvalidModifier;
        }

        try self.append(value.type);
        switch (kind) {
            .function, .event, .@"error" => {
                const name = value.name orelse return error.InvalidIdentifier;
                try identifier(name);
                try self.append(" ");
                try self.append(name);
            },
            else => if (value.name != null) return error.InvalidItem,
        }
        if (kind == .receive or kind == .fallback) {
            if (value.inputs != null) return error.InvalidItem;
            try self.append("() external");
        } else {
            try self.list(value.inputs orelse return error.InvalidItem, kind == .event, 0);
        }
        if (mutability != .nonpayable) {
            try self.append(" ");
            try self.append(@tagName(mutability));
        }
        if (value.outputs) |outputs| {
            if (outputs.len != 0) {
                try self.append(" returns ");
                try self.list(outputs, false, 0);
            }
        }
    }
};

/// Format a complete ABI or fail without returning partial output. The result
/// owns every signature. Retain the original ABI for unsupported inputs,
/// including anonymous events and compiler-specific library types.
pub fn formatAbi(a: Allocator, items: []const abi.Item) Error!abi.Parsed([]const Text) {
    if (items.len > Limits.declarations) return error.LimitExceeded;
    var arena = std.heap.ArenaAllocator.init(a);
    errdefer arena.deinit();
    var w = Writer{ .a = arena.allocator() };
    const signatures = try w.a.alloc(Text, items.len);
    for (items, signatures) |item, *signature| {
        try w.item(item);
        signature.* = w.bytes.items;
        w.bytes = .empty;
    }
    return .{ .arena = arena, .value = signatures };
}

/// Format one declaration into an independent owned string.
pub fn formatAbiItem(a: Allocator, item: abi.Item) Error!abi.Parsed(Text) {
    const doc = try formatAbi(a, &.{item});
    return .{ .arena = doc.arena, .value = doc.value[0] };
}

/// Format parameters without the outer parentheses.
pub fn formatAbiParameters(a: Allocator, params: []const abi.Parameter) Error!abi.Parsed(Text) {
    var arena = std.heap.ArenaAllocator.init(a);
    errdefer arena.deinit();
    var w = Writer{ .a = arena.allocator() };
    try w.parametersOnly(params, true, 0);
    return .{ .arena = arena, .value = w.bytes.items };
}

/// Format a single named or unnamed parameter, allowing an event modifier.
pub fn formatAbiParameter(a: Allocator, param: abi.Parameter) Error!abi.Parsed(Text) {
    return formatAbiParameters(a, &.{param});
}
