# Copyright 2026 Darryl Gamroth
# SPDX-License-Identifier: Apache-2.0

using Pkg

Pkg.activate(@__DIR__)
cd(@__DIR__) do
    # Record the checkout as the portable relative path `..`.
    Pkg.develop(PackageSpec(path = ".."))
end
Pkg.instantiate()
