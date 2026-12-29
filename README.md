# Human-readable Ethereum ABIs in Zig

Parse a function, event or parameter list into an owned Zig value and
serialize it to ABI JSON. For example, `event Sent(address indexed from,
uint value)` has two inputs. The first is indexed and the second has
canonical type `uint256`. Go the other way with `abitype-format` to
render signatures from structured JSON.

## Try it

Use Git and Zig 0.17.1 on Linux x86-64. The package builds offline once
you have a checkout. Node.js and npm are only needed for comparison tests.

```sh
git clone https://github.com/smithersai/abitype-zig.git
cd abitype-zig
zig build example
zig build test --summary all
```

The [example](examples/demo.zig) prints one line on standard error.

```text
Sent indexed=from amount=uint256
```

## Choose a parser

Each function takes an allocator and an input. Use `.value` for the
parsed tree. Call `deinit()` once on its owner. The parser copies its input,
so you can reuse your read buffer immediately. A slice into the tree
expires when you deinitialize the owner.

| Function | Input | Value |
|---|---|---|
| `parseAbi` | A slice of strings, one declaration per string | `[]const Item`, ordered, including overloads |
| `parseAbiItem` | One function, event, error, constructor, fallback or receive declaration | `Item` |
| `parseAbiParameter` | One parameter, such as `"address indexed owner"` | `Parameter` |
| `parseAbiParameters` | A comma-separated list, such as `"uint x, (int, bytes32)[] pairs"` | `[]const Parameter` |

Use `parseAbi` for named structs. A declaration can reference a later
definition. The last definition of a name wins. Structs expand into
tuples with components, and the definitions themselves disappear from
the result. An empty or struct-only ABI gives an empty list.

```zig
var doc = try abi.parseAbi(a, &.{
    "function place(Order[] orders) returns (bool ok)",
    "struct Order { address owner; uint amount; }",
});
defer doc.deinit();
const orders = doc.value[0].inputs.?[0]; // type is "tuple[]"
const amount = orders.components.?[1]; // type is "uint256"
std.debug.print("{s}\n", .{amount.type});
const json = try doc.toJson(a);
defer a.free(json);
std.debug.print("{s}\n", .{json});
```

`toJson` omits absent fields, including `indexed` on unindexed inputs.
The returned bytes have a separate lifetime. Free them with the allocator
passed to `toJson`. Use an empty slice for a present, zero-length list.
For instance, a function without returns has empty `outputs`. Events
have no `outputs` field.

## Format a JSON ABI

From the repository root, build the command and pipe one JSON array
to standard input.

```sh
zig build
tool=./zig-out/bin/abitype-format
example='[{"type":"event","name":"Sent","inputs":[{"type":"address","name":"from","indexed":true},{"type":"uint256","name":"amount"}]}]'
printf '%s\n' "$example" | "$tool"
```

Expect exit 0 and one JSON line on standard output.

```json
["event Sent(address indexed from, uint256 amount)"]
```

Try a case that a signature cannot preserve.

```sh
printf '%s\n' '[{"type":"event","name":"Log","anonymous":true,"inputs":[]}]' | "$tool"
```

Expect exit 2, `AnonymousEvent` on standard error and no standard
output. Keep the **entire original JSON ABI** when an item cannot be
represented. A compiler can also emit a library type such as
`Lib.Data storage`. The formatter returns `InvalidType` for that input.
Repeat the first command with `"$example"` to verify recovery.

### Use the formatter from Zig

Pass an allocator first. The result owns its output independently of
the input and uses the same `deinit()` and `toJson()` conventions as the
parser.

| Function | Input | Value |
|---|---|---|
| `formatAbi` | `[]const Item` | One string per declaration, in order |
| `formatAbiItem` | `Item` | One signature |
| `formatAbiParameter` | `Parameter` | One parameter |
| `formatAbiParameters` | `[]const Parameter` | Comma-separated parameters without enclosing parentheses |

```zig
var text = try abi.formatAbiParameter(a, .{
    .type = "tuple[][2]",
    .name = "orders",
    .components = &.{.{ .type = "address", .name = "buyer" }},
});
defer text.deinit();
std.debug.print("{s}\n", .{text.value});
```

This prints `(address buyer)[][2] orders`. The formatter preserves
integer spelling, names, argument order, array suffixes and indexed event
parameters. It omits `nonpayable`, empty return lists and compiler
`internalType` metadata. The original JSON remains the source of truth.
Formatting and parsing can normalize aliases or discard metadata.

The command accepts up to 1 MiB of JSON including whitespace and rejects
unknown or repeated keys. Pass `inputs` for functions, events, errors
and constructors. Only functions can have `outputs`. Use `payable` for
receive. Supply tuple components explicitly. The library caps a batch at
4,096 declarations, 16,384 parameters, 32 parameter levels and 8 MiB of
signature text. Use ASCII identifiers and Solidity elementary types.
Older Solidity compilers can emit a function's `constant` flag and a
`payable` flag for functions, constructors and fallbacks. Include
`stateMutability` alongside these flags. A conflict or omission produces
`InvalidModifier`.

An invalid batch fails as a whole. The command never writes a partial
array for an input error.

## Use a separate consumer

From the parent of your clone, create a sibling project.

```sh
mkdir abi_consumer
cd abi_consumer
zig init
```

Add this entry inside `.dependencies` in `build.zig.zon`.

```zig
.abitype = .{ .path = "../abitype-zig" },
```

In `build.zig`, immediately after the declaration of `exe`, add the import.

```zig
const dep = b.dependency("abitype", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("abitype", dep.module("abitype"));
```

Replace the consumer's `src/main.zig` with the program below.

```zig
const std = @import("std");
const abi = @import("abitype");

pub fn main() !void {
    var arg = try abi.parseAbiParameter(std.heap.page_allocator, "uint amount");
    defer arg.deinit();
    std.debug.print("{s}\n", .{arg.value.type});
}
```

Run `zig build run` in `abi_consumer`. Expect `uint256` on standard error.
Change `uint amount` to `bytes32 id` and rerun for `bytes32`. Restore the
original input and verify `uint256` again. To remove the experiment, leave
the consumer directory and delete just the scratch project you created.
In an existing project, revert the import, dependency and caller together.

## Compatibility and limits

This is a runtime subset of [abitype](https://github.com/wevm/abitype).
It supports ASCII signatures, integer widths, fixed and dynamic bytes,
arrays, tuples, named structs, indexed event inputs and function
mutability. Use a single space before names and modifiers. Follow the
examples for parentheses and keyword spacing. The three single-string
entry points omit JavaScript array overloads. TypeScript type inference,
Solidity compilation, ABI encoding, selectors, JavaScript error classes
and exact error messages are outside the API.

Parsing can fail with `InvalidSignature`, `InvalidIdentifier`, `InvalidType`,
`InvalidModifier`, `ExpectedItem`, `ExpectedParameter` or `RecursiveStruct`.
A failed parse releases its allocations. Propagate `OutOfMemory` and
`LimitExceeded` separately from syntax errors. Do not treat arbitrary
Solidity source as a signature or use this parser to validate contracts.

The [limits](src/root.zig) apply to one call. They allow 1 MiB of total
input, 4,096 declarations and 32 levels of parameters. Struct validation
and output construction each allow 16,384 parameter nodes. Each expanded
occurrence counts. Both passes share an 8 MiB limit on bytes scanned in
struct bodies, including the declaration header and whitespace.

## Upgrade from 0.1.0

Use a fresh clone. Save the example output and ABI JSON outside the checkout.

```sh
state=$(mktemp -d)
previous=d850bea3c64943f0c557052b1bb8145240007a32
git switch --detach "$previous"
zig build
./zig-out/bin/abitype-demo 2>"$state/before"
```

Expect `Sent indexed=from amount=uint256` and a newline in `before`.
Keep the original ABI with the previous output.

```sh
printf '%s\n' '[{"type":"event","name":"Sent","inputs":[{"type":"address","name":"from","indexed":true},{"type":"uint256","name":"amount"}]}]' >"$state/event.json"
git switch main
git pull --ff-only
zig build
./zig-out/bin/abitype-demo 2>"$state/after"
cmp "$state/before" "$state/after"
./zig-out/bin/abitype-format <"$state/event.json"
```

Expect a silent comparison and the formatter example above. Run the
verification commands below. The parser's JSON result is unchanged.
Rebuild Zig consumers against the updated item and parameter types.
No stored data migration is required.

To roll back in this scratch checkout, remove the newer build outputs
before rebuilding. The older package does not build a formatter.

```sh
git switch --detach "$previous"
rm -rf zig-out
zig build
test ! -e ./zig-out/bin/abitype-format
./zig-out/bin/abitype-demo 2>"$state/rollback"
cmp "$state/before" "$state/rollback"
git switch main
zig build
./zig-out/bin/abitype-format <"$state/event.json"
rm -rf "$state"
```

Expect the same comparison and event signature after recovery.

## Verify a change

From the repository root, use Node.js 24.22.2 with npm and network access
for the two pinned reference packages.

```sh
zig fmt --check build.zig build.zig.zon src examples tests
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
zig build check -Dtarget=x86_64-windows
zig build check -Dtarget=aarch64-macos
npm ci --prefix tests --ignore-scripts --no-fund --no-audit --strict-peer-deps
zig build parity
```

Expect 18 tests in each mode. Cross-target checks compile the test program.
The [comparison suite](tests/parity.mjs) checks all returned fields and
rejection decisions against abitype 1.2.3 and 1.3.0. Each version should
report 5,654 cases, 896 rejections and zero mismatches. The [formatter
suite](tests/format.mjs) compares 13 examples, 1,764 generated
declarations in 36 batches and 7 declarations from Solidity 0.5.17
with both versions. It checks 225 refusals and 8 boundary cases
(3 accepted and 5 refused). These are finite corpora. Compare your own inputs before switching a caller.
Remove `tests/node_modules`, `.zig-cache` and `zig-out` to clean local builds.

The [vendored lexer](vendor/zabi/README.md) comes from zabi with its MIT
license and pinned source hashes. The parser, formatter and public API are covered
by the [project MIT license](LICENSE).
