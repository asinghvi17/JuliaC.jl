module HookToolsMarkdownExt

using HookTools, Markdown

other_value() = 1

function __collect_hook__(code, usermod)
    HookTools.log_hook("HookToolsMarkdownExt", usermod)
    HookTools.mode() == "conflict" && @eval other_value() = 2
    return
end

end
