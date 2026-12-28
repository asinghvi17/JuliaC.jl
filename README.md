## JuliaC

JuliaC is a companion to [PackageCompiler](https://github.com/JuliaLang/PackageCompiler.jl) that streamlines turning Julia code into a native executable, shared library, system image, or intermediate object/bitcode. It provides:

- A CLI app `juliac`
- A simple library API with explicit "compile → link → bundle" steps
- Optional bundling of `libjulia`/stdlibs and artifacts for portable distribution
- Optional trimming of IR, metadata, and unreachable code for smaller binaries on Julia 1.12+

Built on top of `PackageCompiler.jl`.

### Requirements

- Julia 1.12+
- A working C compiler (`clang`/`gcc` on macOS/Linux; MSYS2 mingw on Windows)

### Installation
Install JuliaC as a [Julia app](https://pkgdocs.julialang.org/v1/apps/):

```julia
pkg> app add JuliaC
```

Optional: enable `Pkg` app shims on your shell PATH so you can run `juliac` directly:

```bash
echo 'export PATH="$HOME/.julia/bin:$PATH"' >> ~/.bashrc    # adapt for your shell
```

### Quick start (CLI)

Given an app in `test/AppProject` (see the files in this repository),
compile an executable and produce a self-contained bundle in `build/`:

```bash
juliac \
  --output-exe app_test_exe \
  --bundle build \
  --trim=safe \
  --experimental \
  test/AppProject
```

Notes:
- `--trim[=mode]` enables removing unreachable code; on 1.12 prereleases this implies `--experimental`.
- Define `function @main(args::Vector{String})` in your package or source file to build an executable.
- For simple scripts, a source file may be specified instead of a package directory, but this is not recommended.

### Quick start (without app install)

```bash
julia --project -e "using JuliaC; JuliaC.main(ARGS)" -- \
  --output-exe app_test_exe \
  --bundle build \
  --trim=safe \
  --experimental \
  test/AppProject
```

### CLI reference

- `--output-exe <name>`: Output native executable name (no path). Use `--bundle` to choose destination directory.
- `--output-lib|--output-sysimage|--output-o|--output-bc <path>`: Output path for non-executable artifacts.
- `--project <path>`: Project to instantiate/precompile (defaults to active project).
- `--cpu-target <target>`: CPU target, or list of targets, to compile for, in the syntax of Julia's `--cpu-target` (quote a list for the shell: `--cpu-target='generic;haswell,clone_all'`). Defaults to `JULIA_CPU_TARGET` if set; otherwise to the targets of Julia's system image on Julia 1.13 and later, and to the CPU target of the running Julia before that.
- `--bundle <dir>`: Copy required Julia libs/stdlibs and artifacts next to the output; also sets a relative rpath.
- `--bundle-lazy-artifacts`: Also copy lazy artifacts into the bundle (off by default; opt in
  when your dependencies download artifacts on first use).
- `--privatize[=<salt>]`: Prefix bundled `libjulia` filenames and symbol versions with a salt
  (Unix), isolating runtimes loaded into the same process. By default, the salt is derived
  from the product and Julia versions. An explicit salt must match
  `[A-Za-z_][A-Za-z0-9_]*` and contain at most 8 characters.
- `--trim[=mode]`: Enable code trimming (e.g. `--trim=safe`). Use `--trim=no` to disable.
- `--trim-overrides <file>`: Include a Julia file after JuliaC's own trim overrides (requires `--trim`; may be given more than once; see Trimming).
- `--compile-ccallable`: Export `ccallable` entrypoints (see C-callable section).
- `--experimental`: Forwarded to Julia; required for `--trim` on some builds.
- `--verbose`: Print underlying commands and timing.
- `<file>`: The Julia entry file or package to compile (must define `@main` for executables).

### Library API

```julia
using JuliaC

img = ImageRecipe(
    output_type = "--output-exe",
    file        = "test/AppProject",
    trim_mode   = "safe",
    add_ccallables = false,
    verbose     = true,
)

link = LinkRecipe(
    image_recipe = img,
    outname      = "build/app_test_exe",
)

bun = BundleRecipe(
    link_recipe = link,
    output_dir  = "build", # or `nothing` to skip bundling
)

compile_products(img)
link_products(link)
bundle_products(bun)
```

### Bundling and rpath

When `--bundle` (or `BundleRecipe.output_dir`) is set, JuliaC:
- Places the executable in `<output_dir>/bin` and libraries in `<output_dir>/lib` and `<output_dir>/lib/julia` (Windows: everything under `<output_dir>/bin`).
- Copies required artifacts alongside the bundle.
- Links your output with a relative rpath so the executable finds sibling libs (Unix uses `@loader_path/../lib` or `$ORIGIN/../lib`).
- On macOS, creates convenience versioned `.dylib` symlinks if missing.

This produces a relocatable directory you can distribute.

When using the Library API, set `rpath = "@bundle"` in `LinkRecipe` to use relative rpaths
suitable for a relocatable bundle. The default (`"@julia"`) uses absolute paths to the
current Julia installation, which is convenient for development but not for distribution.

### Trimming

On Julia 1.12+, JuliaC can exclude code proven not to be reachable from entry points, reducing
binary size:

```bash
--trim=safe
```

On certain builds, `--trim` requires `--experimental` (JuliaC will pass it through if needed).

#### Trim overrides

A package may contain code that trimming can't handle, such as a dynamic dispatch that the trim
check rejects. To replace such methods in the build only, put the replacements in a file and pass it
with `--trim-overrides overrides.jl` (repeatable) or `ImageRecipe(; trim_overrides = ["overrides.jl"])`.
JuliaC includes the files in `Main`, in order, after its own overrides, in trimmed builds only (it is
an error to use them otherwise). Relative paths are taken from the working directory.

```julia
# MyPkg.jl is the package given as `file`; MyPkg.parse_option dispatches dynamically
# overrides.jl:
MyPkg.parse_option(s::String) = s == "fast"
```

The files run in the build process after the package is loaded. For kernels (such as for a GPU),
which are compiled by a separate process without the overrides, an override must not change a function
that a kernel uses, and a kernel launch that is reachable only through an override file isn't collected.

### C-callable entrypoints

If you pass `--compile-ccallable` (or set `ImageRecipe.add_ccallables = true`), JuliaC will export `ccallable` entrypoints discovered in your code. This is often used when building libraries intended to be called from C or other languages.

### Experimental build hooks

A trimmed program has no compiler, so code such as GPU kernels must be compiled during its
build. With `--trim` on Julia 1.14+, JuliaC calls two optional hooks on each loaded package
and package extension:

```julia
function __juliac_collect__(code, usermod)
    # iterate `(ci, src)` in `code`; compile, and add methods or entry points
end

function __juliac_verify__(code, usermod)
    # read-only check on the final collected `(ci, src)` pairs before trim verification
end
```

`code` is an iterable of `(Core.CodeInstance, Core.CodeInfo)` pairs, and `usermod` is the
module of the program (that of the package being compiled, or `Main` when compiling a script).

After a `__juliac_collect__` hook adds methods or entry points, JuliaC collects the program's
code again and calls every collection hook with it, until nothing changes. The build fails if
that takes more than 4 passes. Hooks can thus be called several times, and with code they
already handled.

`__juliac_verify__` runs once on the exact final code handed to native codegen, after JuliaC's
trim overrides and before Julia's trim verifier, in every trim mode (including `unsafe`). It
runs after `Base.__finish_build()` and with finalizers disabled, so it must be read-only (no
package loading, subprocesses, or new methods/entry points).

- As a provisional restriction, only one `__juliac_collect__` hook can change a program, as
  others may already have relied on the code it changes. The build fails if a second one does,
  but any number of hooks can inspect the code.
- Any definition counts as a change, also when it isn't used, as does loading a package. Don't
  load packages in the build that have an `__init__`, as that would become part of the program.
- Run compilers in a subprocess. It can load the same packages, but doesn't have the methods of
  a script, nor changes to global variables. JuliaC can't detect such differences, nor changes
  to global variables by other hooks.
- Don't modify `code` or its `CodeInfo` elements: all hooks share the snapshot. Collection runs
  before JuliaC's trim overrides (such as replacing `Base.invokelatest`), so use
  `__juliac_verify__` to catch anything that only became reachable afterwards.
- This interface and the `Core.CodeInstance`/`Core.CodeInfo` internals it exposes are
  experimental and may change.

### Platform notes

- macOS/Linux: requires `clang` or `gcc` available on PATH
- Windows: looks for a MinGW compiler via `LazyArtifacts` or `JULIA_CC`
- You can override the compiler with `ENV["JULIA_CC"]` (e.g. `clang`/`gcc` path)

### Acknowledgements

JuliaC builds on `PackageCompiler.jl` and Julia's own build machinery. Many thanks to their authors and contributors.

### Contributing

Issues and PRs are welcome. Please provide OS, Julia version, and a minimal reproducer when reporting problems.

### License

MIT. See the LICENSE file for details.
