module TrimOverridesPkg

# a dynamic dispatch, which the trim check rejects unless this method is overridden
reject(x) = Base.inferencebarrier(x) + 1

function (@main)(args::Vector{String})
    println(Core.stdout, reject(1))
    return 0
end

end
