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
          "module HookProgram\n$program\nimport HookTools: __juliac_collect__, __juliac_verify__\nend")
    # hooks of a script are ignored
    script = joinpath(project, "program.jl")
    write(script, "$program\n__juliac_collect__(code, usermod) = error(\"called\")\n__juliac_verify__(code, usermod) = error(\"called\")")
    # program calling a function only through `Base.invokelatest`
    invokelatest_script = joinpath(project, "invokelatest.jl")
    write(invokelatest_script, """
        using HookTools, Markdown
        function (@main)(args::Vector{String})
            println(Core.stdout, Base.invokelatest(HookTools.hidden_by_invokelatest))
            return 0
        end
        """)

    # program that reaches `launch` only through a method that an override file replaces
    launch_script = joinpath(project, "launch.jl")
    write(launch_script, """
        using HookTools
        helper() = nothing
        function (@main)(args::Vector{String})
            helper()
            return 0
        end
        """)
    launch_override = joinpath(project, "launch_override.jl")
    write(launch_override, "helper() = HookTools.launch()")

    # program without Markdown loaded upfront, to test hooks loaded during a collect pass
    late_script = joinpath(project, "late.jl")
    write(late_script, """
        using HookTools
        function (@main)(args::Vector{String})
            println(Core.stdout, HookTools.value())
            return 0
        end
        """)

    # returns the calls of hooks, and the output if the build failed
    log = joinpath(project, "calls.txt")
    function build(mode, file; trim_mode="safe", trim_overrides=String[])
        rm(log; force=true)
        img = ImageRecipe(; file, output_type="--output-exe", trim_mode,
                          cpu_target="native", quiet=true, trim_overrides,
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
    collect_pass(usermod) = ["HookTools:collect $usermod", "HookToolsMarkdownExt:collect $usermod"]
    verify_pass(usermod) = ["HookTools:verify $usermod", "HookToolsMarkdownExt:verify $usermod"]

    if isdefined(Base, :Compiler) && isdefined(Base.Compiler, :write_image!)
        for (file, usermod) in (project => "HookProgram", script => "Main")
            img, calls, failure = build("", file)
            @test failure === nothing
            # the first hook adds a method, so there's another collect pass, then one verify pass
            @test sort(calls) == sort([repeat(collect_pass(usermod), 2); verify_pass(usermod)])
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
        @test length(calls) == 6

        # code only reachable after `Base.invokelatest` override is visible to `__juliac_verify__`
        for trim_mode in ("safe", "unsafe")
            _, calls, failure = build("invokelatest", invokelatest_script; trim_mode)
            @test failure === nothing
            @test sort(calls) == sort([collect_pass("Main"); verify_pass("Main")])
        end

        # a launch that is only reachable through an override file isn't collected, and the
        # build must stop in the verify hook
        _, _, failure = build("launch", launch_script)
        @test failure === nothing
        _, _, failure = build("launch", launch_script; trim_overrides=[launch_override])
        @test contains(failure, "Verification hook from HookTools failed")
        @test contains(failure, "launch without a compiled kernel")

        _, _, failure = build("error", script)
        @test contains(failure, "Collection hook from HookTools failed")
        @test contains(failure, "deliberate failure")
        @test contains(failure, "HookTools.jl:") # the backtrace
        _, calls, failure = build("diverge", script)
        @test contains(failure, "after 4 passes, last from HookTools")
        @test length(calls) == 8
        _, _, failure = build("conflict", script)
        @test contains(failure, r"hooks from both HookTools\w* and HookTools\w* changed")

        # verification hook errors (including under `--trim=unsafe`) and mutation checks
        for trim_mode in ("safe", "unsafe")
            _, _, failure = build("verify_error", script; trim_mode)
            @test contains(failure, "Verification hook from HookTools failed")
            @test contains(failure, "deliberate verify failure")
            @test contains(failure, "HookTools.jl:") # the backtrace
        end
        for mode in ("verify_mutate", "verify_entrypoint")
            _, _, failure = build(mode, script)
            @test contains(failure, "Verification hook from HookTools changed the program")
        end

        # hooks loaded during collection participate in subsequent passes and obey the guard
        _, calls, failure = build("late_load", late_script)
        @test failure === nothing
        @test "HookToolsMarkdownExt:collect Main" in calls
        @test "HookToolsMarkdownExt:verify Main" in calls
        _, _, failure = build("late_conflict", late_script)
        @test contains(failure, r"hooks from both HookTools\w* and HookTools\w* changed")

        # build-time cleanup (`atexit` or finalizers) cannot redefine methods after a
        # collection hook changed code
        for mode in ("atexit_mutate", "finalizer_mutate")
            _, _, failure = build(mode, script)
            @test contains(failure, "Build-time cleanup")
        end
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
