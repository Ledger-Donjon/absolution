//! Include path discovery for zig cc compatibility.

const aro = @import("aro");
const std = @import("std");

/// Add Zig's bundled compiler and libc headers as system include paths.
pub fn addZigCcImplicitIncludes(driver: *aro.Driver, resource_dir: []const u8) !void {
    const comp = driver.comp;
    const zig_lib_dir = try std.fs.path.join(comp.arena, &.{ resource_dir, "lib" });
    const compiler_include = try std.fs.path.join(comp.arena, &.{ zig_lib_dir, "include" });
    try driver.includes.append(comp.gpa, .{ .kind = .system, .path = compiler_include });

    const target = comp.target.toZigTarget();
    if (!std.zig.target.canBuildLibC(&target)) return;

    const libc_dirs = try std.zig.LibCDirs.detectFromBuilding(
        comp.arena,
        .initCwd(zig_lib_dir),
        &target,
    );
    for (libc_dirs.libc_include_dir_list) |path| {
        try driver.includes.append(comp.gpa, .{ .kind = .system, .path = path });
    }
}

fn includeDirsForTarget(
    arena: std.mem.Allocator,
    resource_dir: []const u8,
    target: *const std.Target,
) ![]const []const u8 {
    if (!std.zig.target.canBuildLibC(target)) return &.{};
    const zig_lib_dir = try std.fs.path.join(arena, &.{ resource_dir, "lib" });
    return (try std.zig.LibCDirs.detectFromBuilding(
        arena,
        .initCwd(zig_lib_dir),
        target,
    )).libc_include_dir_list;
}

fn testTarget(query: []const u8) !std.Target {
    return std.zig.system.resolveTargetQuery(
        std.testing.io,
        try std.Target.Query.parse(.{ .arch_os_abi = query }),
    );
}

test "uses Zig libc directories for GNU targets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const target = try testTarget("x86_64-linux-gnu");
    const dirs = try includeDirsForTarget(arena.allocator(), "prefix", &target);

    try std.testing.expectEqual(@as(usize, 4), dirs.len);
    try std.testing.expectEqualStrings("prefix/lib/libc/include/x86-linux-gnu", dirs[0]);
    try std.testing.expectEqualStrings("prefix/lib/libc/include/generic-glibc", dirs[1]);
    try std.testing.expectEqualStrings("prefix/lib/libc/include/x86-linux-any", dirs[2]);
    try std.testing.expectEqualStrings("prefix/lib/libc/include/any-linux-any", dirs[3]);
}

test "uses Zig libc directories for musl targets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const target = try testTarget("aarch64-linux-musl");
    const dirs = try includeDirsForTarget(arena.allocator(), "prefix", &target);

    try std.testing.expectEqualStrings("prefix/lib/libc/include/aarch64-linux-musl", dirs[0]);
    try std.testing.expectEqualStrings("prefix/lib/libc/include/generic-musl", dirs[1]);
}

test "uses Zig libc directory for Darwin targets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const target = try testTarget("aarch64-macos-none");
    const dirs = try includeDirsForTarget(arena.allocator(), "prefix", &target);

    try std.testing.expectEqual(@as(usize, 1), dirs.len);
    try std.testing.expectEqualStrings("prefix/lib/libc/include/any-darwin-any", dirs[0]);
}

test "omits libc directories for freestanding targets" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const target = try testTarget("wasm32-freestanding-none");
    const dirs = try includeDirsForTarget(arena.allocator(), "prefix", &target);

    try std.testing.expectEqual(@as(usize, 0), dirs.len);
}
