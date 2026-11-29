const std = @import("std");
const zon = @import("build.zig.zon");

/// Single source of truth: `.version` in `build.zig.zon`.
const version = zon.version;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Exposes `@import("build_options").version`.
    const options = b.addOptions();
    options.addOption([]const u8, "version", versionString(b));

    // Public Pollock module.
    const pollock_mod = b.addModule("pollock", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    pollock_mod.addImport("pollock", pollock_mod);
    pollock_mod.addImport("build_options", options.createModule());

    // Pollock executable.
    const pollock_exe = b.addExecutable(.{
        .name = "pollock",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "pollock", .module = pollock_mod },
            },
        }),
    });

    b.installArtifact(pollock_exe);

    // Run executable.
    const run_command = b.addRunArtifact(pollock_exe);
    run_command.addPassthruArgs();
    const run_step = b.step("run", "Run Pollock");
    run_step.dependOn(&run_command.step);

    // Unit tests.
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/tests.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "pollock", .module = pollock_mod },
            },
        }),
    });

    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run unit tests.");
    test_step.dependOn(&run_tests.step);
}

/// Returns "<version>" if `HEAD` is exactly on a release tag, otherwise "<version>-dev+<hash>". Without git it
/// returns "<version>-dev".
fn versionString(b: *std.Build) []const u8 {
    if (b.runFallible(&.{ "git", "describe", "--exact-match", "--tags", "HEAD" }, .{}) == .success)
        return version;

    return switch (b.runFallible(&.{ "git", "rev-parse", "--short", "HEAD" }, .{})) {
        .success => |output| b.fmt("{s}-dev+{s}", .{ version, std.mem.trim(u8, output, " \n\r") }),
        else => b.fmt("{s}-dev", .{version}),
    };
}
