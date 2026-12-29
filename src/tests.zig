const std = @import("std");
const api = @import("root.zig");
const t = std.testing;
const a = t.allocator;

test "declarations preserve order and overloads" {
    var doc = try api.parseAbi(a, &.{
        "function balanceOf(address who) view returns (uint)",
        "function balanceOf(address who, address token) external pure returns (uint256)",
        "event Moved(address indexed from, uint amount)",
        "error Failed(uint code)",
        "constructor(address payable owner) payable",
        "fallback() external",
        "receive() external payable",
    });
    defer doc.deinit();
    try t.expectEqual(7, doc.value.len);
    try t.expectEqualStrings("uint256", doc.value[0].outputs.?[0].type);
    try t.expectEqualStrings("pure", doc.value[1].stateMutability.?);
    try t.expectEqual(2, doc.value[1].inputs.?.len);
    try t.expectEqual(true, doc.value[2].inputs.?[0].indexed.?);
    try t.expect(doc.value[2].inputs.?[1].indexed == null);
    try t.expect(doc.value[3].outputs == null);
    const constructor = doc.value[4];
    try t.expect(constructor.name == null and constructor.outputs == null);
    try t.expectEqualStrings("payable", constructor.stateMutability.?);
    try t.expectEqualStrings("address", constructor.inputs.?[0].type);
    try t.expectEqualStrings("owner", constructor.inputs.?[0].name.?);
    try t.expectEqualStrings("nonpayable", doc.value[5].stateMutability.?);
    try t.expectEqualStrings("payable", doc.value[6].stateMutability.?);
    for (doc.value[5..]) |special| {
        try t.expect(special.inputs == null and special.outputs == null and special.name == null);
    }
    var simple = try api.parseAbiItem(a, "constructor()");
    defer simple.deinit();
    try t.expectEqualStrings("nonpayable", simple.value.stateMutability.?);
    try t.expectEqual(0, simple.value.inputs.?.len);
}

test "inline tuples keep suffixes and component names" {
    var item = try api.parseAbiItem(a, "function set((uint x, (int, bytes32)[])[] values) payable");
    defer item.deinit();
    const arg = item.value.inputs.?[0];
    try t.expectEqualStrings("tuple[]", arg.type);
    try t.expectEqualStrings("x", arg.components.?[0].name.?);
    try t.expectEqualStrings("int256", arg.components.?[1].components.?[0].type);
    const json = try item.toJson(a);
    defer a.free(json);
    try t.expect(std.mem.indexOf(u8, json, "null") == null);
}

test "single parameter and parameter list" {
    var param = try api.parseAbiParameter(a, "uint[3][] memory amounts");
    defer param.deinit();
    try t.expectEqualStrings("uint256[3][]", param.value.type);
    var params = try api.parseAbiParameters(a, "uint a, bytes32 b");
    defer params.deinit();
    try t.expectEqual(2, params.value.len);
}

test "result and encoded JSON have independent lifetimes" {
    var source = "event Read(bytes indexed key)".*;
    const data = blk: {
        var item = try api.parseAbiItem(a, &source);
        defer item.deinit();
        @memset(&source, 'x');
        try t.expectEqualStrings("Read", item.value.name.?);
        try t.expectEqualStrings("key", item.value.inputs.?[0].name.?);
        break :blk try item.toJson(a);
    };
    defer a.free(data);
    try t.expectEqualStrings("{\"name\":\"Read\",\"type\":\"event\",\"inputs\":[{\"type\":\"bytes\",\"name\":\"key\",\"indexed\":true}]}", data);
}

test "nested and shadowed definitions expand in forward references" {
    var doc = try api.parseAbi(a, &.{
        "function record(Order[] orders) returns (Line)",
        "struct Order { address owner; Line[] lines }",
        "struct Line { int obsolete; }",
        "struct Line { uint count;; bytes32 id; }",
    });
    defer doc.deinit();
    try t.expectEqual(1, doc.value.len);
    const order = doc.value[0].inputs.?[0];
    try t.expectEqualStrings("tuple[]", order.type);
    const lines = order.components.?[1];
    try t.expectEqualStrings("tuple[]", lines.type);
    try t.expectEqualStrings("uint256", lines.components.?[0].type);
    try t.expectEqualStrings("id", doc.value[0].outputs.?[0].components.?[1].name.?);
    var empty = try api.parseAbi(a, &.{});
    defer empty.deinit();
    try t.expectEqual(0, empty.value.len);
    var defs = try api.parseAbi(a, &.{"struct S { uint }"});
    defer defs.deinit();
    try t.expectEqual(0, defs.value.len);
    try t.expectError(error.ExpectedItem, api.parseAbiItem(a, "struct S { uint }"));
}

test "invalid syntax and modifiers do not become partial results" {
    try t.expectError(error.InvalidSignature, api.parseAbiItem(a, "function f()#"));
    try t.expectError(error.InvalidSignature, api.parseAbiItem(a, "function f()\x00ignored"));
    try t.expectError(error.InvalidSignature, api.parseAbiItem(a, "receive() external"));
    try t.expectError(error.InvalidSignature, api.parseAbiItem(a, "event E(uint"));
    try t.expectError(error.InvalidModifier, api.parseAbiItem(a, "function f(uint indexed x)"));
    try t.expectError(error.InvalidModifier, api.parseAbiParameter(a, "address memory account"));
    try t.expectError(error.InvalidModifier, api.parseAbiParameter(a, "address  payable account"));
    try t.expectError(error.InvalidSignature, api.parseAbiItem(a, "constructor() nonpayable"));
    try t.expectError(error.InvalidType, api.parseAbiParameters(a, "uint, bytes33"));
    try t.expectError(error.ExpectedParameter, api.parseAbiParameter(a, "uint x,"));
    try t.expectError(error.ExpectedParameter, api.parseAbiParameter(a, "int, address"));
    try t.expectError(error.InvalidIdentifier, api.parseAbiParameters(a, "uint bool"));
    try t.expectError(error.RecursiveStruct, api.parseAbi(a, &.{ "struct A { B[] b; }", "struct B { A a; }" }));
    try t.expectError(error.InvalidType, api.parseAbi(a, &.{"struct T { Unknown item; }"}));
}

test "long definitions cannot amplify work through repeated expansion" {
    const raw = try a.alloc(u8, api.Limits.bytes / 4);
    defer a.free(raw);
    @memset(raw, ' ');
    const head = "struct Big { uint x;";
    @memcpy(raw[0..head.len], head);
    raw[raw.len - 1] = '}';
    const one = "function use(Big value)";
    var refs: [33][]const u8 = @splat(one);
    refs[0] = raw;
    var doc = try api.parseAbi(a, refs[0..32]);
    defer doc.deinit();
    try t.expectEqual(31, doc.value.len);
    try t.expectError(error.LimitExceeded, api.parseAbi(a, &refs));
}

test "definition prepass does not subtract from the result parameter limit" {
    const field = "S,";
    const count = api.Limits.parameters / 2;
    const prefix = "function f(";
    const source = try a.alloc(u8, prefix.len + field.len * count + 5);
    defer a.free(source);
    @memcpy(source[0..prefix.len], prefix);
    for (0..count) |i| @memcpy(source[prefix.len + i * field.len ..][0..field.len], field);
    const end = source.len - 5;
    source[end - 1] = ')';
    const def = "struct S { uint x; }";
    var doc = try api.parseAbi(a, &.{ def, source[0..end] });
    defer doc.deinit();
    try t.expectEqual(count, doc.value[0].inputs.?.len);
    @memcpy(source[end - 1 ..], ",uint)");
    try t.expectError(error.LimitExceeded, api.parseAbi(a, &.{ def, source }));
}

test "byte, declaration and depth limits" {
    const source = try a.alloc(u8, api.Limits.bytes + 1);
    defer a.free(source);
    @memset(source, 'a');
    @memcpy(source[0..5], "uint ");
    var param = try api.parseAbiParameter(a, source[0..api.Limits.bytes]);
    defer param.deinit();
    try t.expectEqual(api.Limits.bytes - 5, param.value.name.?.len);
    try t.expectError(error.LimitExceeded, api.parseAbiParameter(a, source));
    const signatures: [api.Limits.declarations + 1][]const u8 = @splat("function f()");
    try t.expectError(error.LimitExceeded, api.parseAbi(a, &signatures));
    const left: [api.Limits.depth]u8 = @splat('(');
    const right: [api.Limits.depth]u8 = @splat(')');
    const too_deep = left ++ "bool" ++ right;
    try t.expectError(error.LimitExceeded, api.parseAbiParameters(a, too_deep));
}

fn exerciseAllocations(allocator: std.mem.Allocator) !void {
    var doc = try api.parseAbi(allocator, &.{
        "event Batch(Pair[] pairs)",
        "struct Pair { uint x; int y; }",
    });
    defer doc.deinit();
    const json = try doc.toJson(allocator);
    defer allocator.free(json);
    try t.expect(json.len > 0);
}

test "allocation failures leave no owned memory behind" {
    try t.checkAllAllocationFailures(a, exerciseAllocations, .{});
}
