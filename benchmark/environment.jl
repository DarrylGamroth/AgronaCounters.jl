# Copyright 2026 Darryl Gamroth
# SPDX-License-Identifier: Apache-2.0

using Pkg

function _benchmark_command_value(command::Cmd)
    try
        return strip(read(pipeline(command; stderr = devnull), String))
    catch
        return "unavailable"
    end
end

function print_benchmark_environment()
    repository_root = normpath(joinpath(@__DIR__, ".."))
    revision = _benchmark_command_value(
        `git -C $repository_root rev-parse HEAD`
    )
    status = _benchmark_command_value(
        `git -C $repository_root status --short`
    )
    kernel_release =
        Sys.iswindows() ? string(Sys.KERNEL) :
        _benchmark_command_value(`uname -r`)

    println("Source revision: ", revision)
    println("Source tree: ", isempty(status) ? "clean" : "dirty")
    println("Julia: ", VERSION)
    println("Active project: ", Base.active_project())
    println("CPU: ", Sys.CPU_NAME)
    println("OS/architecture: ", Sys.KERNEL, "/", Sys.ARCH)
    println("Kernel: ", kernel_release)
    println("Julia threads: ", Threads.nthreads())
    println("Julia command: ", Base.julia_cmd())
    Pkg.status(; mode = Pkg.PKGMODE_PROJECT)
    return nothing
end
