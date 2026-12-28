module HookTools

value() = "not set by the hook"
extra_entrypoint() = nothing
const invokelatest_hits = Ref(0)
@noinline hidden_by_invokelatest() = (invokelatest_hits[] += 1)
atexit_value() = 1
const added_entrypoint = Ref(false)
const loaded_ext = Ref(false)
const launches = Ref(0)
@noinline launch() = (launches[] += 1; nothing) # with an effect, so that it isn't optimized away
const kernel_compiled = Ref(false)

mode() = get(ENV, "JULIAC_HOOK_MODE", "")

# logs a call of the hook in this package, or of the one in its extension
log_hook(name, usermod) =
    open(io -> println(io, name, " ", nameof(usermod)), ENV["JULIAC_HOOK_LOG"], "a")

has_method(code, f, tt=()) = let m = which(f, tt)
    any(((ci, _),) -> Base.Compiler.get_ci_mi(ci).def === m, code)
end

function __juliac_collect__(code, usermod)
    log_hook("HookTools:collect", usermod)
    if mode() == "error"
        error("deliberate failure")
    elseif mode() == "entrypoint" # which doesn't define anything
        if !added_entrypoint[]
            Base.Experimental.entrypoint(extra_entrypoint, ())
            added_entrypoint[] = true
        else
            # The next collection should include the new root.
            has_method(code, extra_entrypoint) || error("missing entry point")
        end
    elseif mode() == "invokelatest"
        # Not yet reachable before JuliaC rebinds `Base.invokelatest`.
        has_method(code, hidden_by_invokelatest) && error("unexpectedly visible during collect")
    elseif mode() == "launch" # compiles the kernel of each launch it finds
        has_method(code, launch) && (kernel_compiled[] = true)
    elseif mode() == "late_load" || mode() == "late_conflict"
        if !loaded_ext[]
            loaded_ext[] = true
            Base.require(Base.PkgId(Base.UUID("d6f4376e-aef5-505a-96c1-9c027394607a"), "Markdown"))
        end
    elseif mode() == "atexit_mutate"
        if value() == "not set by the hook"
            @eval value() = "SET_BY_THE_HOOK"
            atexit(() -> @eval atexit_value() = 2)
        end
    elseif mode() == "finalizer_mutate"
        if value() == "not set by the hook"
            @eval value() = "SET_BY_THE_HOOK"
            obj = Ref{Any}(Ref(1))
            finalizer(_ -> @eval(atexit_value() = 2), obj[])
            atexit(() -> (obj[] = nothing))
        end
    elseif mode() == "diverge" || value() == "not set by the hook"
        @eval value() = "SET_BY_THE_HOOK"
    end
    return
end

function __juliac_verify__(code, usermod)
    log_hook("HookTools:verify", usermod)
    if mode() == "verify_error"
        error("deliberate verify failure")
    elseif mode() == "verify_mutate"
        @eval value() = "MUTATED_IN_VERIFY"
    elseif mode() == "verify_entrypoint"
        Base.Experimental.entrypoint(extra_entrypoint, ())
    elseif mode() == "launch"
        has_method(code, launch) && !kernel_compiled[] && error("launch without a compiled kernel")
    elseif mode() == "invokelatest"
        # Visible in the final collected code after JuliaC rebinds `Base.invokelatest`.
        has_method(code, hidden_by_invokelatest) || error("missing invokelatest target in verify")
    end
    return
end

end
