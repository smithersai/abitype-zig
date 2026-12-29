# Solidity tokens

The two unmodified files and their [MIT license](LICENSE) come from
[zabi at fac9a38](https://github.com/Raiden1411/zabi/tree/fac9a383437a171dcb8f1d3d3074595d444337ec/src/human-readable).
The package uses the lexer and token definitions for Solidity syntax.
Its higher-level parser targets a different Zig compiler.

| File | SHA-256 |
|---|---|
| lexer.zig | `6fe2fa521dc3846a003a610e9f8341d6c4d5e5adf5b805851f64341d4792d175` |
| tokens.zig | `4f9610c47133786122bda4dbaaab76e95f9fd8652569f76054dc92fa075c426c` |

For an update, take both files and the license at the same upstream
revision. Check the hashes, then run the native and differential tests
before updating the pin. Keep local syntax decisions in the parser.
