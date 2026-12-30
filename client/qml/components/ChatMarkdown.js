.pragma library

// Preserve fenced source verbatim for the copy button. Qt handles inline Markdown.
function blocks(raw) {
    const parts = []
    let lines = [], fence = "", lang = ""
    function flush() {
        let text = lines.join("\n")
        if (fence) parts.push({type:"code", lang:lang, content:text})
        else if (text.trim()) {
            // Give separate paragraphs breathing room without restarting numbered lists.
            const list = /^\s*(?:\d+[.)]|[-+*])\s/
            const paragraphs = text.replace(/^\n+|\n+$/g,"").split(/\n[ \t]*\n+/)
            for (const paragraph of paragraphs) {
                if (!paragraph.trim()) continue
                const previous = parts[parts.length-1]
                if (previous?.type==="markdown" && list.test(previous.content) && list.test(paragraph))
                    previous.content += "\n\n" + paragraph
                else parts.push({type:"markdown",content:paragraph})
            }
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
    flush()
    return parts
}

// Do not let model output load HTML or remote images. Keep inline code literal.
function safeText(text) {
    // Two trailing spaces preserve chat line breaks in Markdown prose.
    text = text.replace(/^(?!.*\|)(.*\S)[ \t]*\n/gm,"$1  \n")
    return text.split(/(`+[^`\n]+`+)/g).map((part,i) => i%2 ? part :
        part.replace(/</g,"&lt;").replace(/!\[/g,"&#33;[")).join("")
}
