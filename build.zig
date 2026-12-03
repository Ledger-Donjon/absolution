const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const strip = b.option(bool, "strip", "Strip debug info from the binary");
    const version_str = b.option(
        []const u8,
        "version",
        "Version string embedded in the binary (shown in --help)",
    ) orelse "dev";

    const build_options = b.addOptions();
    build_options.addOption([]const u8, "version", version_str);

    const aro_dep = b.dependency("aro", .{
        .target = target,
        .optimize = optimize,
    });
    const clap_dep = b.dependency("clap", .{
        .target = target,
        .optimize = optimize,
    });

    const mod = b.addModule("absolution", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "aro", .module = aro_dep.module("aro") },
        },
    });

    const exe = b.addExecutable(.{
        .name = "absolution",
        .root_module = b.createModule(.{
            .strip = strip,
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "absolution", .module = mod },
                .{ .name = "clap", .module = clap_dep.module("clap") },
            },
        }),
    });
    exe.root_module.addOptions("build_options", build_options);

    b.installArtifact(exe);
    install_zig_cc_sysroot_headers(b);
    install_cmake_modules(b);
    install_license_files(b);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    run_cmd.addPassthruArgs();

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });

    const run_mod_tests = b.addRunArtifact(mod_tests);

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });

    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);
}

/// Install CMake package files so that `find_package(Absolution)` works after
/// `zig build` installs to a prefix.  Files land in `lib/cmake/Absolution/`.
pub fn install_cmake_modules(b: *std.Build) void {
    b.installDirectory(.{
        .source_dir = b.path("cmake"),
        .install_dir = .prefix,
        .install_subdir = "lib/cmake/Absolution",
    });
}

pub fn install_license_files(b: *std.Build) void {
    for ([_][]const u8{ "LICENSE", "THIRD-PARTY-NOTICES" }) |name| {
        b.installFile(name, name);
    }
}

pub fn install_zig_cc_sysroot_headers(b: *std.Build) void {
    // Bundle the same header sysroot that `zig cc` uses so absolution's parsing
    // follows Zig's include resolution order and remains self-hosted.
    //
    // `zig cc -E -v` (Linux/glibc example) shows:
    //   <zig-lib>/include
    //   <zig-lib>/libc/include/x86-linux-gnu
    //   <zig-lib>/libc/include/generic-glibc
    //   <zig-lib>/libc/include/x86-linux-any
    //   <zig-lib>/libc/include/any-linux-any
    //   /usr/local/include
    //   /usr/include
    //
    // We preserve this layout under `zig-out/lib/...` so the runtime can add
    // these directories in the same order without depending on the host.

    const zig_exe_dir = std.fs.path.dirname(b.graph.zig_exe) orelse
        @panic("Zig executable path has no parent directory");
    const zig_lib_dir = b.pathResolve(&.{ zig_exe_dir, "lib" });
    const zig_include_dir = b.pathResolve(&.{ zig_lib_dir, "include" });
    b.installDirectory(.{
        .source_dir = .{ .cwd_relative = zig_include_dir },
        .install_dir = .prefix,
        .install_subdir = "lib/include",
    });

    const zig_libc_include_dir = b.pathResolve(&.{ zig_lib_dir, "libc", "include" });
    b.installDirectory(.{
        .source_dir = .{ .cwd_relative = zig_libc_include_dir },
        .install_dir = .prefix,
        .install_subdir = "lib/libc/include",
    });
}
