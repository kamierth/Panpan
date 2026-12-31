.pragma library

// Preserve fenced source verbatim for the copy button. Qt handles inline Markdown.
function blocks(raw, streaming) {
    const parts = []
    let lines = [], fence = "", lang = ""
    function flush() {
        let text = lines.join("\n")
        if (fence) parts.push({type:"code", lang:lang, content:text})
        else if (text.trim()) {
            // Keep consecutive Markdown prose in one TextEdit so mouse selection
            // can span headings, paragraphs, lists, quotes, and tables.
            parts.push({type:"markdown", content:text.replace(/^\n+|\n+$/g,"")})
        }
        lines = []
    }
    for (const line of raw.replace(/\r\n?/g,"\n").split("\n")) {
        const match = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line)
        if (!fence && match) {
            flush()
            fence = match[1]
            lang = match[2].trim().split(/\s+/)[0] || "Code"
        } else if (fence && match && match[1].startsWith(fence) && !match[2].trim()) {
            flush()
            fence = ""
        } else lines.push(line)
    }
    // The last line can end in the middle of a delimiter. Never modify the
    // stored response; only stabilize the pending line for the live preview.
    if (streaming && lines.length) {
        const last = lines.length-1
        const tail = lines[last]
        if (fence) {
            if (tail.trim() && fence.startsWith(tail.trim())) lines.pop()
        } else if (/^ {0,3}(`{1,2}|~{1,2}|#{1,6}|\*{1,2})$/.test(tail)) {
            lines.pop()
        } else {
            lines[last] = previewInline(tail)
        }
    }
    flush()
    return parts
}

// Close unfinished inline spans for display only. Skip escaped markers
// and ignore bold syntax inside code.
function previewInline(text) {
    let code = "", bold = false
    for (const token of (text.match(/\\.|`+|\*\*/g) || [])) {
        if (token[0] === "`") {
            if (!code) code = token
            else if (code === token) code = ""
        } else if (!code && token === "**") bold = !bold
    }
    if (code) text = text.endsWith(code) ? text.slice(0,-code.length) : text + code
    if (bold) {
        if (text.endsWith("**")) return text.slice(0,-2)
        text = text.replace(/\*?\s*$/, "**")
    }
    return text
}

// Do not let model output load HTML or remote images. Keep inline code literal.
function safeText(text) {
    // Two trailing spaces preserve single line breaks in Markdown prose without
    // disturbing blank-line paragraph separators.
    text = text.replace(/^(?!.*\|)(.*\S)[ \t]*\n(?!\n)/gm,"$1  \n")
    return text.split(/(`+[^`\n]+`+)/g).map((part,i) => i%2 ? part :
        part.replace(/</g,"&lt;").replace(/!\[/g,"&#33;[")).join("")
}
