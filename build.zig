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

/// Returns the version string embedded in the build as `build_options.version`.
///
/// - `HEAD` carries the tag `v<version>`: returns `<version>`.
/// - `HEAD` has no matching tag: returns `<version>-dev+<YYYYMMDD>.<short hash>`, where the date is
///   the commit date, so the string is stable for a given commit.
/// - git unavailable or not a repository: returns `<version>-dev`.
///
/// Aborts the build if `HEAD` carries a release-style tag (`v...`) but none of its tags is
/// `v<version>`, since that means the tag and `build.zig.zon` disagree. Other tags on the same
/// commit are ignored.
fn versionString(b: *std.Build) []const u8 {
    // The git tag that `HEAD` must carry to count as a release build of `version`.
    const expected_tag = "v" ++ version;

    switch (b.runFallible(&.{ "git", "tag", "--points-at", "HEAD" }, .{})) {
        .success => |output| {
            var tags = std.mem.tokenizeAny(u8, output, "\r\n");
            var release_tag_found = false;

            while (tags.next()) |tag| {
                if (std.mem.eql(u8, tag, expected_tag))
                    return version;

                if (tag.len > 1 and tag[0] == 'v')
                    release_tag_found = true;
            }

            if (release_tag_found) {
                std.process.fatal(
                    "HEAD has a release tag, but none matches '{s}' (build.zig.zon version is '{s}')",
                    .{ expected_tag, version },
                );
            }
        },
        else => {},
    }

    return switch (b.runFallible(&.{ "git", "show", "-s", "--date=format:%Y%m%d", "--format=%cd.%h", "HEAD" }, .{})) {
        .success => |output| b.fmt("{s}-dev+{s}", .{ version, std.mem.trim(u8, output, " \n\r") }),
        else => b.fmt("{s}-dev", .{version}),
    };
}
