module HookToolsMarkdownExt

using HookTools, Markdown

other_value() = 1

function __juliac_collect__(code, usermod)
    HookTools.log_hook("HookToolsMarkdownExt:collect", usermod)
    HookTools.mode() in ("conflict", "late_conflict") && @eval other_value() = 2
    return
end

function __juliac_verify__(code, usermod)
    HookTools.log_hook("HookToolsMarkdownExt:verify", usermod)
    return
end

end
