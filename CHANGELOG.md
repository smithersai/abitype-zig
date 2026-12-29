# Changelog

## 0.2.0

Format ABI items, parameters and complete JSON ABIs in Zig. The new
[`abitype-format` command](README.md#format-a-json-abi) writes one array
of signatures or fails without partial output. Anonymous events and
compiler-specific library types need the original ABI. Legacy mutability
flags must match the explicit state. Parser JSON output stays the same.

[Upgrade from 0.1.0](README.md#upgrade-from-010) covers rebuilding callers,
checking saved inputs and rolling back.

## 0.1.0

Initial Zig 0.17.1 release. Parse human-readable ABI items, parameters
and declarations with struct expansion. Serialize owned results to ABI
JSON. Compare behavior with the two pinned abitype versions using
`zig build parity` after installing the [test dependencies](README.md#verify-a-change).
