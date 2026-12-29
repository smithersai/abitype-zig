const std = @import("std");
const Lexer = @import("zabi_lexer").Lexer;
const abi = @import("root.zig");
const Parameter = abi.Parameter;
const Item = abi.Item;
const Limits = abi.Limits;
const Text = []const u8;
const Error = error{
    OutOfMemory,
    InvalidSignature,
    InvalidType,
    InvalidIdentifier,
    InvalidModifier,
    ExpectedParameter,
    RecursiveStruct,
    LimitExceeded,
};

const Context = enum { function, event, plain, parameter };

fn eq(left: Text, right: Text) bool {
    return std.mem.eql(u8, left, right);
}

fn matches(s: Text, options: []const Text) bool {
    for (options) |candidate| if (eq(s, candidate)) return true;
    return false;
}

fn digits(text: Text) bool {
    for (text) |c| if (!std.ascii.isDigit(c)) return false;
    return text.len != 0;
}

pub fn elementary(token: Text) ?Text {
    if (matches(token, &.{ "address", "string", "bool", "bytes", "function" })) return token;
    if (eq(token, "uint")) return "uint256";
    if (eq(token, "int")) return "int256";
    for ([_]Text{ "uint", "int", "bytes" }) |prefix| {
        if (!std.mem.startsWith(u8, token, prefix)) continue;
        const rest = token[prefix.len..];
        if (!digits(rest) or rest[0] == '0') return null;
        const size = std.fmt.parseInt(u16, rest, 10) catch return null;
        if (eq(prefix, "bytes")) return if (size <= 32) token else null;
        return if (size <= 256 and size % 8 == 0) token else null;
    }
    return null;
}

const Definition = struct {
    source: [:0]const u8,
    active: bool = false,
};

pub const Document = struct {
    a: std.mem.Allocator,
    definitions: std.StringHashMapUnmanaged(Definition) = .empty,
    budget: usize = Limits.parameters,
    bytes: usize = Limits.bytes,
    expansion_left: usize = Limits.expansion_bytes,

    fn copy(doc: *Document, source: Text) Error![:0]const u8 {
        if (source.len > doc.bytes) return error.LimitExceeded;
        doc.bytes -= source.len;
        if (std.mem.indexOfScalar(u8, source, 0) != null) return error.InvalidSignature;
        const owned = try doc.a.alloc(u8, source.len + 1);
        @memcpy(owned[0..source.len], source);
        owned[source.len] = 0;
        return owned[0..source.len :0];
    }

    pub fn parse(doc: *Document, declarations: []const Text) Error![]const Item {
        if (declarations.len > Limits.declarations) return error.LimitExceeded;
        var sources: std.ArrayList([:0]const u8) = .empty;
        // Collect definitions first so an item may precede its struct.
        for (declarations) |raw| {
            const source = try doc.copy(raw);
            var parser = Parser.init(doc, source);
            if (parser.eat("struct")) {
                if (parser.last_end != "struct".len or !parser.separated(true)) return error.InvalidSignature;
                const name = try parser.identifier();
                if (!parser.separated(true) or !eq(parser.token, "{")) return error.InvalidSignature;
                const entry = try doc.definitions.getOrPut(doc.a, name);
                // As in abitype, a later definition shadows an earlier one.
                entry.value_ptr.* = .{ .source = source };
            } else {
                try sources.append(doc.a, source);
            }
        }
        // Check unused definitions too. Expansion counts each occurrence to
        // bound the output size even for deeply shared struct declarations.
        var it = doc.definitions.valueIterator();
        while (it.next()) |def| _ = try doc.expand(def, 0);
        // Definition validation and the returned tree have separate budgets.
        doc.budget = Limits.parameters;
        const items = try doc.a.alloc(Item, sources.items.len);
        for (sources.items, items) |source, *item| {
            var parser = Parser.init(doc, source);
            item.* = try parser.declaration();
            if (parser.token.len != 0) return error.InvalidSignature;
        }
        return items;
    }

    fn expand(doc: *Document, def: *Definition, depth: usize) Error![]const Parameter {
        if (def.active) return error.RecursiveStruct;
        // Bound rescanning of large definitions even if they have few fields.
        if (depth >= Limits.depth or def.source.len > doc.expansion_left) return error.LimitExceeded;
        doc.expansion_left -= def.source.len;
        def.active = true;
        defer def.active = false;
        var parser = Parser.init(doc, def.source);
        try parser.require("struct");
        _ = try parser.identifier();
        try parser.require("{");
        var fields: std.ArrayList(Parameter) = .empty;
        while (!parser.eat("}")) {
            if (parser.eat(";")) continue;
            try fields.append(doc.a, try parser.parameter(.plain, depth + 1));
            if (!eq(parser.token, "}")) try parser.require(";");
        }
        if (parser.token.len != 0 or fields.items.len == 0) return error.InvalidSignature;
        return fields.items;
    }

    pub fn parameters(doc: *Document, input: Text) Error![]const Parameter {
        var parser = Parser.init(doc, try doc.copy(input));
        const params = try parser.list(.parameter, 0, "");
        if (params.len == 0) return error.ExpectedParameter;
        return params;
    }
};

const Parser = struct {
    doc: *Document,
    lexer: Lexer,
    token: Text = "",
    start: usize = 0,
    last_end: usize = 0,
    can_name: bool = false,

    fn init(doc: *Document, source: [:0]const u8) Parser {
        var p = Parser{ .doc = doc, .lexer = Lexer.init(source) };
        _ = p.advance();
        return p;
    }

    fn advance(p: *Parser) Text {
        const previous = p.token;
        p.last_end = p.start + previous.len;
        const scanned = p.lexer.scan();
        const loc = scanned.location;
        p.can_name = switch (scanned.syntax) {
            .Identifier, .Constructor, .Receive, .Fallback => true,
            else => false,
        };
        p.start = loc.start;
        p.token = p.lexer.currentText[loc.start..loc.end];
        return previous;
    }

    fn eat(p: *Parser, word: Text) bool {
        if (!eq(p.token, word)) return false;
        _ = p.advance();
        return true;
    }

    fn require(p: *Parser, word: Text) Error!void {
        if (!p.eat(word)) return error.InvalidSignature;
    }

    fn identifier(p: *Parser) Error!Text {
        if (!p.can_name) return error.InvalidIdentifier;
        return p.advance();
    }

    // A parameter name or modifier needs one whitespace character. A
    // signature keyword needs one literal space in the reference grammar.
    fn separated(p: *Parser, literal_space: bool) bool {
        return p.start == p.last_end + 1 and (!literal_space or p.lexer.currentText[p.last_end] == ' ');
    }

    fn keyword(p: *Parser, options: []const Text) Error!?Text {
        if (!matches(p.token, options)) return null;
        if (!p.separated(true)) return error.InvalidSignature;
        return p.advance();
    }

    fn list(p: *Parser, context: Context, depth: usize, end: Text) Error![]const Parameter {
        var items: std.ArrayList(Parameter) = .empty;
        while (!eq(p.token, end)) {
            try items.append(p.doc.a, try p.parameter(context, depth));
            if (!p.eat(",")) break;
        }
        if (end.len != 0) try p.require(")") else if (p.token.len != 0) return error.InvalidSignature;
        return items.items;
    }

    fn parameter(p: *Parser, context: Context, depth: usize) Error!Parameter {
        if (p.doc.budget == 0 or depth >= Limits.depth) return error.LimitExceeded;
        p.doc.budget -= 1;
        var result = Parameter{ .type = "tuple" };
        if (p.eat("(")) {
            const fields = try p.list(.plain, depth + 1, ")");
            if (fields.len == 0) return error.ExpectedParameter;
            result.components = fields;
        } else if (elementary(p.token)) |kind| {
            result.type = kind;
            _ = p.advance();
            if (eq(kind, "address") and eq(p.token, "payable")) {
                if (!p.separated(false)) return error.InvalidModifier;
                _ = p.advance();
            }
        } else if (p.doc.definitions.getPtr(p.token)) |def| {
            _ = p.advance();
            result.components = try p.doc.expand(def, depth);
        } else return error.InvalidType;

        const suffix = p.last_end;
        while (eq(p.token, "[")) {
            if (p.start != p.last_end) return error.InvalidType;
            _ = p.advance();
            if (p.start != p.last_end) return error.InvalidType;
            if (digits(p.token)) _ = p.advance();
            if (p.start != p.last_end) return error.InvalidType;
            try p.require("]");
        }
        if (p.last_end > suffix) {
            result.type = try std.mem.concat(p.doc.a, u8, &.{ result.type, p.lexer.currentText[suffix..p.last_end] });
        }
        if (matches(p.token, &.{ "indexed", "memory", "calldata", "storage" }) and !p.separated(false)) return error.InvalidModifier;
        if (p.eat("indexed")) {
            if (context != .event and context != .parameter) return error.InvalidModifier;
            result.indexed = true;
        } else if (matches(p.token, &.{ "memory", "calldata", "storage" })) {
            if (context != .function and context != .parameter) return error.InvalidModifier;
            if (result.components == null and !matches(result.type, &.{ "bytes", "string" }) and !std.mem.endsWith(u8, result.type, "]")) return error.InvalidModifier;
            _ = p.advance();
        }
        if (p.token.len != 0 and !matches(p.token, &.{ ",", ")", ";", "}" })) {
            if (!p.separated(false)) return error.InvalidIdentifier;
            result.name = try p.identifier();
        }
        return result;
    }

    fn declaration(p: *Parser) Error!Item {
        const source = p.lexer.currentText;
        if (p.start != 0 or source.len == 0 or std.ascii.isWhitespace(source[source.len - 1])) return error.InvalidSignature;
        const kind = p.advance();
        var item = Item{ .type = kind };
        if (matches(kind, &.{ "receive", "fallback" })) {
            if (p.start != p.last_end) return error.InvalidSignature;
            try p.require("(");
            try p.require(")");
            if (try p.keyword(&.{"external"}) == null) return error.InvalidSignature;
            item.stateMutability = try p.keyword(&.{"payable"}) orelse "nonpayable";
            if (eq(kind, "receive") and !eq(item.stateMutability.?, "payable")) return error.InvalidSignature;
            return item;
        }
        const func = eq(kind, "function");
        const constructor = eq(kind, "constructor");
        if (!constructor) {
            if (!func and !matches(kind, &.{ "error", "event" })) return error.InvalidSignature;
            if (!p.separated(true) or p.token.len == 0) return error.InvalidIdentifier;
            const first = p.token[0];
            if (!std.ascii.isAlphabetic(first) and first != '_' and first != '$') return error.InvalidIdentifier;
            item.name = p.advance();
        }
        if (p.start != p.last_end) return error.InvalidSignature;
        try p.require("(");
        const context: Context = if (func) .function else if (eq(kind, "event")) .event else .plain;
        item.inputs = try p.list(context, 0, ")");
        if (constructor) {
            item.stateMutability = try p.keyword(&.{"payable"}) orelse "nonpayable";
        } else if (func) {
            _ = try p.keyword(&.{ "external", "public" });
            item.stateMutability = try p.keyword(&.{ "pure", "view", "payable", "nonpayable" }) orelse "nonpayable";
            item.outputs = &.{};
            if (try p.keyword(&.{"returns"}) != null) {
                if (p.start != p.last_end and !p.separated(true)) return error.InvalidSignature;
                try p.require("(");
                item.outputs = try p.list(.function, 0, ")");
            }
        }
        return item;
    }
};
