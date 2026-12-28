@testset "Trim overrides" begin
    pkg = joinpath(@__DIR__, "TrimOverridesPkg")
    dir = mktempdir()
    override = joinpath(dir, "override.jl")
    write(override, "TrimOverridesPkg.reject(x::Int) = 42\n")
    other = joinpath(dir, "other.jl")
    write(other, "TrimOverridesPkg.reject(x::Int) = 43\n")
    recipe(; kwargs...) = ImageRecipe(; file=pkg, output_type="--output-exe", cpu_target="native",
                                      quiet=true, kwargs...)
    function run_built(img, name)
        link = LinkRecipe(image_recipe=img, outname=joinpath(dir, name))
        link_products(link)
        bundle_products(BundleRecipe(link_recipe=link, output_dir=joinpath(dir, "bundle_$name")))
        exe = joinpath(dir, "bundle_$name", "bin", Sys.iswindows() ? "$name.exe" : name)
        return readchomp(`$exe`)
    end

    @test_throws "requires a trimmed build" compile_products(recipe(trim_overrides=[override]))
    @test_throws "file not found" compile_products(recipe(trim_mode="safe", trim_overrides=[override * ".missing"]))
    @test_throws "Failed to compile" redirect_stderr(devnull) do
        compile_products(recipe(trim_mode="safe"))
    end

    # a relative path is made absolute before the build starts; later files win
    img = recipe(trim_mode="safe", trim_overrides=["override.jl", "other.jl"])
    cd(() -> compile_products(img), dir)
    @test run_built(img, "recipe") == "43"

    # the command line flag
    outdir = joinpath(dir, "cli")
    JuliaC._main_cli(["--output-exe", "cli", "--trim=safe", "--trim-overrides", override,
                      "--bundle", outdir, "--quiet", pkg])
    @test readchomp(`$(joinpath(outdir, "bin", Sys.iswindows() ? "cli.exe" : "cli"))`) == "42"
    @test_throws "requires an argument" JuliaC._main_cli(["--trim-overrides"])
end
