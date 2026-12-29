const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    // -Dstrip=true drops debug info and symbols from installed binaries.
    const strip = b.option(bool, "strip", "Strip debug info from installed binaries") orelse false;

    // Library module (pure core + file layer): reused by tests and consumers.
    const mod = b.addModule("zsparse", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
    });

    // Native CLI.
    const exe = b.addExecutable(.{
        .name = "zsparse",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{
                .{ .name = "zsparse", .module = mod },
            },
        }),
    });
    b.installArtifact(exe);

    // Static C ABI library for cgo: zig-out/lib/libzsparse.a
    const lib = b.addLibrary(.{
        .linkage = .static,
        .name = "zsparse",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/c_abi.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    lib.bundle_compiler_rt = true;
    b.installArtifact(lib);

    // wasm module for wazero: zig-out/bin/zsparse.wasm
    const wasm_target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
    });
    const wasm = b.addExecutable(.{
        .name = "zsparse",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/wasm.zig"),
            .target = wasm_target,
            .optimize = optimize,
            .strip = strip,
        }),
    });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    const wasm_install = b.addInstallFileWithDir(wasm.getEmittedBin(), .bin, "zsparse.wasm");
    const wasm_step = b.step("wasm", "Build the wasm module (zig-out/bin/zsparse.wasm)");
    wasm_step.dependOn(&wasm_install.step);
    b.getInstallStep().dependOn(&wasm_install.step);

    const run_step = b.step("run", "Run the CLI");
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    run_step.dependOn(&run_cmd.step);

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });
    const run_mod_tests = b.addRunArtifact(mod_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
}
