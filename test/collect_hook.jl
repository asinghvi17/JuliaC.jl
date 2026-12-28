@testset "Collection hooks" begin
    project = mktempdir()
    mkdir(joinpath(project, "src"))
    write(joinpath(project, "Project.toml"), """
        name = "HookProgram"
        uuid = "5e0d1f7c-93f5-4b1f-8f0e-3b8f3c0c7a55"
        version = "0.1.0"
        [deps]
        HookTools = "929c8272-3c58-4b5f-8c8e-27b696bc21b2"
        Markdown = "d6f4376e-aef5-505a-96c1-9c027394607a"
        [sources]
        HookTools = {path = $(repr(joinpath(@__DIR__, "HookTools")))}
        """)
    # Markdown loads the extension, whose hook only looks at the code. JuliaC also replaces
    # Markdown's `__init__`, but only after running the hooks.
    program = """
        using HookTools, Markdown
        function (@main)(args::Vector{String})
            println(Core.stdout, HookTools.value())
            return 0
        end
        """
    # importing the hook doesn't call it more often
    write(joinpath(project, "src", "HookProgram.jl"),
          "module HookProgram\n$program\nimport HookTools: __collect_hook__\nend")
    # hooks of a script are ignored
    script = joinpath(project, "program.jl")
    write(script, "$program\n__collect_hook__(code, usermod) = error(\"called\")")

    # returns the calls of hooks, and the output if the build failed
    log = joinpath(project, "calls.txt")
    function build(mode, file)
        rm(log; force=true)
        img = ImageRecipe(; file, output_type="--output-exe", trim_mode="safe",
                          cpu_target="native", quiet=true,
                          (isdir(file) ? (;) : (; project))...)
        output = joinpath(project, "build.log")
        failed = withenv("JULIAC_HOOK_LOG" => log, "JULIAC_HOOK_MODE" => mode) do
            open(io -> redirect_stderr(io) do
                try
                    compile_products(img)
                    false
                catch
                    true
                end
            end, output, "w")
        end
        calls = isfile(log) ? readlines(log) : String[]
        return img, calls, failed ? read(output, String) : nothing
    end
    pass(usermod) = ["HookTools $usermod", "HookToolsMarkdownExt $usermod"]

    if isdefined(Base, :Compiler) && isdefined(Base.Compiler, :write_image!)
        for (file, usermod) in (project => "HookProgram", script => "Main")
            img, calls, failure = build("", file)
            @test failure === nothing
            # the first hook adds a method, so there's another pass
            @test sort(calls) == sort(repeat(pass(usermod), 2))
            link = LinkRecipe(image_recipe=img, outname=joinpath(project, "program"))
            link_products(link)
            bundle = joinpath(project, "bundle_$usermod")
            bundle_products(BundleRecipe(link_recipe=link, output_dir=bundle))
            exe = joinpath(bundle, "bin", Sys.iswindows() ? "program.exe" : "program")
            @test readchomp(`$exe`) == "SET_BY_THE_HOOK"
        end

        # adding an entry point also needs another pass
        _, calls, failure = build("entrypoint", script)
        @test failure === nothing
        @test length(calls) == 4

        _, _, failure = build("error", script)
        @test contains(failure, "Collection hook from HookTools failed")
        @test contains(failure, "deliberate failure")
        @test contains(failure, r"__collect_hook__\(.*\n.*HookTools\.jl:\d+") # the backtrace
        _, calls, failure = build("diverge", script)
        @test contains(failure, "after 4 passes, last from HookTools")
        @test length(calls) == 8
        _, _, failure = build("conflict", script)
        @test contains(failure, r"hooks from both HookTools\w* and HookTools\w* changed")
    else # hooks are ignored before Julia 1.14
        _, calls, failure = build("error", script)
        @test failure === nothing
        @test isempty(calls)
    end

    # and without trimming. (this doesn't write any output, as compiling everything is slow)
    rm(log; force=true)
    buildscript = joinpath(JuliaC.SCRIPTS_DIR, "juliac-buildscript.jl")
    cmd = `$(Base.julia_cmd()) --startup-file=no $buildscript --source $script --output-lib --trim=no`
    load_path = join([@__DIR__, "@stdlib"], Sys.iswindows() ? ';' : ':')
    @test success(addenv(cmd, "JULIA_LOAD_PATH" => load_path, "JULIAC_HOOK_LOG" => log,
                         "JULIAC_HOOK_MODE" => "error"))
    @test !isfile(log)
end
