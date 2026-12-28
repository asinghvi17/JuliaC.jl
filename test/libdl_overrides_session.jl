# Run by libdl_overrides.jl in a separate process, since it replaces `Libdl.dlopen`:
#     julia libdl_overrides_session.jl <juliac-libdl-overrides.jl>
using Libdl, Test

# the keys that the script computed with regular expressions before
function regex_key(fname)
    if Sys.iswindows()
        m = match(r"^(.*?)(?:-([0-9]+))?\.dll$"sa, fname)
        m === nothing && return fname
        return m.captures[2] === nothing ? string(m.captures[1], ".dll") :
                                           string(m.captures[1], "-", m.captures[2], ".dll")
    elseif Sys.isapple()
        m = match(r"^(.*?)(?:\.([0-9]+)(?:\.[0-9]+)*)?\.dylib$"sa, fname)
        m === nothing && return fname
        return m.captures[2] === nothing ? string(m.captures[1], ".dylib") :
                                           string(m.captures[1], ".", m.captures[2], ".dylib")
    else
        m = match(r"^(.*?)(?:\.so(?:\.([0-9]+)(?:\.[0-9]+)*)?)$"sa, fname)
        m === nothing && return fname
        return m.captures[2] === nothing ? string(m.captures[1], ".so") :
                                           string(m.captures[1], ".so.", m.captures[2])
    end
end

include(ARGS[1])

@testset "SONAME-style keys" begin
    names = ["libz.so", "libz.so.1", "libz.so.1.3.1", "libLLVM.so.18.1jl", "libLLVM-18jl.so",
             "libcublasLt.so.13", "libsomething.so", "lib.sole.so.3", "libfoo.so.", "libfoo.so..1",
             "libfoo.so.1a", "libfoo", "libfoo.so.1.so.2", "libz.dylib", "libz.1.dylib",
             "libz.1.3.1.dylib", "libz.a.1.dylib", "libz.1..2.dylib", ".dylib", "libz.dll",
             "libz-1.dll", "libz-1-2.dll", "lib-z.dll", "libz-.dll", "-.dll", "libz-1a.dll", "",
             "libü.so.1", "ü-1.dll", "ü.1.dylib"]
    for name in names
        @test Libdl._soname_key(joinpath("/some/dir", name)) == regex_key(name)
    end
end

@testset "dlopen" begin
    # `throw_error` is still a constant for the caller: no `nothing` unless asked for
    @test Base.infer_return_type(p -> Libdl.dlopen(p), (String,)) == Ptr{Cvoid}
    @test Base.infer_return_type(p -> Libdl.dlopen(p, Libdl.RTLD_LAZY), (String,)) == Ptr{Cvoid}
    @test Base.infer_return_type(p -> Libdl.dlopen(p; throw_error=false), (String,)) ==
          Union{Nothing, Ptr{Cvoid}}

    # an absolute path finds a loaded library with the same key
    h = Libdl.dlopen("libjulia")
    path = Libdl.dlpath(h)
    @test isabspath(path)
    @test Libdl.dlopen(path) == Libdl.dlopen(path)
    @test Libdl.dlopen(joinpath(@__DIR__, "nonexistent", "libnothing.so.1"); throw_error=false) === nothing
    @test_throws ErrorException Libdl.dlopen(joinpath(@__DIR__, "nonexistent", "libnothing.so.1"))
end
