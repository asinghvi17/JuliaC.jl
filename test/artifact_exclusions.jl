using Pkg
using Pkg.Artifacts

@testset "Artifact package exclusions" begin
    mktempdir() do root
        hashes = map(name -> create_artifact(dir -> write(joinpath(dir, "payload"), name)),
                     ("shared", "excluded", "included"))
        packages = map((("Excluded_jll", "1f942100-c44b-43e7-b37d-d00356c3fe9c", hashes[2]),
                        ("Included_jll", "25613c40-e82b-4ffd-b76c-a5add65e62ad", hashes[3]))) do (name, uuid, hash)
            pkg = joinpath(root, name)
            mkpath(joinpath(pkg, "src"))
            write(joinpath(pkg, "Project.toml"), "name = \"$name\"\nuuid = \"$uuid\"\nversion = \"1.0.0\"\n")
            write(joinpath(pkg, "src", "$name.jl"), "module $name end\n")
            download_info = [("file:///unused", repeat("0", 64))] # makes the artifacts selectable
            bind_artifact!(joinpath(pkg, "Artifacts.toml"), "shared", hashes[1]; download_info)
            bind_artifact!(joinpath(pkg, "Artifacts.toml"), "unique", hash; download_info)
            pkg
        end
        project = joinpath(root, "project")
        mkpath(project)
        write(joinpath(project, "Project.toml"), "[deps]\n")
        Pkg.activate(() -> Pkg.develop([PackageSpec(path=p) for p in packages]; io=devnull), project)

        function bundle(artifacts)
            output = mktempdir(root)
            product = joinpath(output, "product")
            cp(Base.julia_cmd().exec[1], product) # a real binary, so macOS codesigning works
            image = ImageRecipe(instantiated_project=project, output_type="--output-lib", quiet=true)
            link = LinkRecipe(image_recipe=image, outname=product)
            bundle_products(BundleRecipe(link_recipe=link, output_dir=output, artifacts=artifacts))
            return joinpath(output, "share", "julia", "artifacts")
        end
        bundled = bundle(Dict("Excluded_jll" => :none))
        @test isdir(joinpath(bundled, string(hashes[1]))) # still selected by Included_jll
        @test !isdir(joinpath(bundled, string(hashes[2])))
        @test isdir(joinpath(bundled, string(hashes[3])))
        bundled = bundle(Dict{String,Symbol}())
        @test all(hash -> isdir(joinpath(bundled, string(hash))), hashes)
        @test_throws ArgumentError bundle(Dict("Unknown_jll" => :none))
        @test_throws ArgumentError bundle(Dict("Excluded_jll" => :some))
    end
end
