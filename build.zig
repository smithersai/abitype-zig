const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const lexer = b.createModule(.{
        .root_source_file = b.path("vendor/zabi/lexer.zig"),
        .target = target,
        .optimize = optimize,
    });
    const lib = b.addModule("abitype", .{
        .root_source_file = b.path("src/root.zig"),
        .imports = &.{.{ .name = "zabi_lexer", .module = lexer }},
        .target = target,
        .optimize = optimize,
    });

    const tests = b.addTest(.{ .root_module = lib });
    b.step("check", "Type-check tests for the target").dependOn(&tests.step);
    b.step("test", "Run unit tests").dependOn(&b.addRunArtifact(tests).step);

    const demo = b.addExecutable(.{
        .name = "abitype-demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/demo.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "abitype", .module = lib }},
        }),
    });
    b.installArtifact(demo);
    b.step("example", "Parse an indexed event").dependOn(&b.addRunArtifact(demo).step);

    const formatter = b.addExecutable(.{
        .name = "abitype-format",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/format.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "abitype", .module = lib }},
        }),
    });
    b.installArtifact(formatter);

    const runner = b.addExecutable(.{
        .name = "abitype-batch",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/batch.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "abitype", .module = lib }},
        }),
    });
    const compare = b.addSystemCommand(&.{ "node", "tests/parity.mjs" });
    compare.addArtifactArg(runner);
    const compare_format = b.addSystemCommand(&.{ "node", "tests/format.mjs" });
    compare_format.addArtifactArg(formatter);
    const parity = b.step("parity", "Compare parsing and formatting with two abitype versions");
    parity.dependOn(&compare.step);
    parity.dependOn(&compare_format.step);
}
