module HookTools

value() = "not set by the hook"
extra_entrypoint() = nothing
const added_entrypoint = Ref(false)

mode() = get(ENV, "JULIAC_HOOK_MODE", "")

# logs a call of the hook in this package, or of the one in its extension
log_hook(name, usermod) =
    open(io -> println(io, name, " ", nameof(usermod)), ENV["JULIAC_HOOK_LOG"], "a")

function __collect_hook__(code, usermod)
    log_hook("HookTools", usermod)
    if mode() == "error"
        error("deliberate failure")
    elseif mode() == "entrypoint" # which doesn't define anything
        if !added_entrypoint[]
            Base.Experimental.entrypoint(extra_entrypoint, ())
            added_entrypoint[] = true
        else
            # The next collection should include the new root.
            method = which(extra_entrypoint, ())
            any(ci -> ci isa Core.CodeInstance && Base.Compiler.get_ci_mi(ci).def === method,
                code.codeinfos) || error("missing entry point")
        end
    elseif mode() == "diverge" || value() == "not set by the hook"
        @eval value() = "SET_BY_THE_HOOK"
    end
    return
end

end
