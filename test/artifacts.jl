using Pkg
using Pkg.Artifacts

@testset "Artifact preferences" begin
    mktempdir() do root
        uuid = "41480752-3de8-49dc-b441-f3df01c86c3e"
        pkg = joinpath(root, "Choice_jll")
        project = joinpath(root, "project")
        mkpath.((joinpath(pkg, "src"), joinpath(pkg, ".pkg"), project))
        write(joinpath(pkg, "Project.toml"), "name = \"Choice_jll\"\nuuid = \"$uuid\"\nversion = \"1.0.0\"\n")
        write(joinpath(pkg, "src", "Choice_jll.jl"), "module Choice_jll end\n")
        hashes = map(("default", "preferred")) do choice
            hash = create_artifact(dir -> write(joinpath(dir, "choice"), choice))
            bind_artifact!(joinpath(pkg, "Artifacts.toml"), choice, hash)
            hash
        end
        # The selector reads preferences, which only see the active project.
        write(joinpath(pkg, ".pkg", "select_artifacts.jl"), """
            using TOML
            choice = get(Base.get_preferences(Base.UUID("$uuid")), "choice", "default")
            artifacts = TOML.parsefile(joinpath(@__DIR__, "..", "Artifacts.toml"))
            TOML.print(stdout, Dict("payload" => artifacts[choice]))
            """)
        write(joinpath(project, "Project.toml"), "[deps]\nChoice_jll = \"$uuid\"\n")
        write(joinpath(project, "LocalPreferences.toml"), "[Choice_jll]\nchoice = \"preferred\"\n")
        Pkg.activate(() -> Pkg.develop(path=pkg; io=devnull), project)

        # A Pkg app shim sets JULIA_LOAD_PATH to JuliaC's own project, which has no "@".
        separator = Sys.iswindows() ? ';' : ':'
        for load_path in (nothing, join((mkpath(joinpath(root, "other")), "@stdlib"), separator))
            output = mktempdir(root)
            product = joinpath(output, "product")
            cp(Base.julia_cmd().exec[1], product) # a real binary, so macOS codesigning works
            image = ImageRecipe(instantiated_project=project, output_type="--output-lib", quiet=true)
            link = LinkRecipe(image_recipe=image, outname=product)
            active = Base.ACTIVE_PROJECT[]
            withenv("JULIA_LOAD_PATH" => load_path) do
                bundle_products(BundleRecipe(link_recipe=link, output_dir=output))
            end
            @test Base.ACTIVE_PROJECT[] == active
            bundled = joinpath(output, "share", "julia", "artifacts")
            @test isfile(joinpath(bundled, string(hashes[2]), "choice"))
            @test !isdir(joinpath(bundled, string(hashes[1])))
        end
    end
end
