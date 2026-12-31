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

// Render common LaTeX math expressions to clean Unicode text so Qt's
// MarkdownText never leaks raw delimiters (\[ \], $$ $$) or commands (\times).
const MATH_SYMBOLS = {
    times: "×", cdot: "·", div: "÷", pm: "±", mp: "∓", ast: "∗", star: "★",
    le: "≤", leq: "≤", ge: "≥", geq: "≥", ne: "≠", neq: "≠",
    approx: "≈", equiv: "≡", sim: "∼", simeq: "≃", cong: "≅", propto: "∝",
    to: "→", rightarrow: "→", leftarrow: "←", leftrightarrow: "↔",
    Rightarrow: "⇒", Leftarrow: "⇐", Leftrightarrow: "⇔", iff: "⇔", mapsto: "↦",
    infty: "∞", sum: "∑", prod: "∏", int: "∫", oint: "∮", partial: "∂", nabla: "∇",
    forall: "∀", exists: "∃", in: "∈", notin: "∉", ni: "∋",
    subset: "⊂", subseteq: "⊆", supset: "⊃", supseteq: "⊇",
    cup: "∪", cap: "∩", emptyset: "∅", varnothing: "∅", setminus: "∖",
    land: "∧", wedge: "∧", lor: "∨", vee: "∨", neg: "¬", lnot: "¬",
    oplus: "⊕", otimes: "⊗", circ: "∘", bullet: "•",
    dots: "…", ldots: "…", cdots: "⋯", vdots: "⋮", ddots: "⋱",
    mid: "|", parallel: "∥", perp: "⊥", angle: "∠", triangle: "△",
    lfloor: "⌊", rfloor: "⌋", lceil: "⌈", rceil: "⌉", langle: "⟨", rangle: "⟩",
    alpha: "α", beta: "β", gamma: "γ", delta: "δ", epsilon: "ε", varepsilon: "ε",
    zeta: "ζ", eta: "η", theta: "θ", vartheta: "ϑ", iota: "ι", kappa: "κ",
    lambda: "λ", mu: "μ", nu: "ν", xi: "ξ", pi: "π", varpi: "ϖ",
    rho: "ρ", sigma: "σ", varsigma: "ς", tau: "τ", upsilon: "υ",
    phi: "φ", varphi: "φ", chi: "χ", psi: "ψ", omega: "ω",
    Gamma: "Γ", Delta: "Δ", Theta: "Θ", Lambda: "Λ", Xi: "Ξ",
    Pi: "Π", Sigma: "Σ", Upsilon: "Υ", Phi: "Φ", Psi: "Ψ", Omega: "Ω",
    sin: "sin", cos: "cos", tan: "tan", cot: "cot", sec: "sec", csc: "csc",
    arcsin: "arcsin", arccos: "arccos", arctan: "arctan",
    sinh: "sinh", cosh: "cosh", tanh: "tanh",
    log: "log", ln: "ln", lg: "lg", exp: "exp", lim: "lim",
    min: "min", max: "max", sup: "sup", inf: "inf", gcd: "gcd", lcm: "lcm",
    mod: "mod", bmod: "mod", det: "det", arg: "arg", deg: "deg", dim: "dim"
}

const SUP_MAP = {
    "0":"⁰","1":"¹","2":"²","3":"³","4":"⁴","5":"⁵","6":"⁶","7":"⁷","8":"⁸","9":"⁹",
    "+":"⁺","-":"⁻","=":"⁼","(":"⁽",")":"⁾","n":"ⁿ","i":"ⁱ"
}

const SUB_MAP = {
    "0":"₀","1":"₁","2":"₂","3":"₃","4":"₄","5":"₅","6":"₆","7":"₇","8":"₈","9":"₉",
    "+":"₊","-":"₋","=":"₌","(":"₍",")":"₎",
    "a":"ₐ","e":"ₑ","o":"ₒ","x":"ₓ","h":"ₕ","k":"ₖ","l":"ₗ","m":"ₘ","n":"ₙ","p":"ₚ","s":"ₛ","t":"ₜ","i":"ᵢ","j":"ⱼ"
}

function mapChars(text, table) {
    let out = ""
    for (let i = 0; i < text.length; i++) {
        const ch = table[text[i]]
        if (!ch) return ""
        out += ch
    }
    return out
}

function readGroup(s, pos) {
    while (pos < s.length && (s[pos] === " " || s[pos] === "\t")) pos++
    if (pos >= s.length) return { text: "", end: pos }
    if (s[pos] !== "{") {
        if (s[pos] === "\\") {
            const m = /^\\([a-zA-Z]+|[^a-zA-Z])/.exec(s.slice(pos))
            if (m) return { text: m[0], end: pos + m[0].length }
        }
        return { text: s[pos], end: pos + 1 }
    }
    let depth = 0, start = pos + 1
    for (let i = pos; i < s.length; i++) {
        if (s[i] === "\\" && i + 1 < s.length) { i++; continue }
        if (s[i] === "{") depth++
        else if (s[i] === "}") {
            depth--
            if (depth === 0) return { text: s.slice(start, i), end: i + 1 }
        }
    }
    return { text: s.slice(start), end: s.length }
}

function wrapIfCompound(text) {
    const t = text.trim()
    return /[+\-\s]/.test(t) && !(t.startsWith("(") && t.endsWith(")")) ? "(" + t + ")" : t
}

function renderMath(expr) {
    let s = expr.replace(/\\begin\{(?:aligned|align\*?|equation\*?|gather\*?|split)\}/g, "")
                .replace(/\\end\{(?:aligned|align\*?|equation\*?|gather\*?|split)\}/g, "")
                .replace(/\\begin\{cases\}/g, "{ ")
                .replace(/\\end\{cases\}/g, " }")
                .replace(/\s*&\s*/g, " ")
                .replace(/\\left\s*\./g, "")
                .replace(/\\right\s*\./g, "")
                .replace(/\\(?:left|right|big|Big|bigg|Bigg|displaystyle|textstyle)\b/g, "")
    let out = ""
    let i = 0
    while (i < s.length) {
        const ch = s[i]
        if (ch === "\\") {
            if (s[i + 1] === "\\") { out += "\n"; i += 2; continue }
            if (s[i + 1] === "," || s[i + 1] === ";" || s[i + 1] === ":" || s[i + 1] === " ") {
                out += " "; i += 2; continue
            }
            if (s[i + 1] === "!") { i += 2; continue }
            if (i + 1 < s.length && "{}%_$&#|".indexOf(s[i + 1]) >= 0) {
                out += s[i + 1]; i += 2; continue
            }
            const m = /^\\([a-zA-Z]+)/.exec(s.slice(i))
            if (!m) { out += ch; i++; continue }
            const cmd = m[1]
            i += m[0].length
            if (cmd === "quad" || cmd === "qquad") { out += " "; continue }
            if (cmd === "frac" || cmd === "dfrac" || cmd === "tfrac") {
                const a = readGroup(s, i)
                const b = readGroup(s, a.end)
                i = b.end
                out += wrapIfCompound(renderMath(a.text)) + " / " + wrapIfCompound(renderMath(b.text))
                continue
            }
            if (cmd === "sqrt") {
                let root = ""
                if (s[i] === "[") {
                    const close = s.indexOf("]", i + 1)
                    if (close > i) { root = s.slice(i + 1, close).trim(); i = close + 1 }
                }
                const g = readGroup(s, i)
                i = g.end
                const body = renderMath(g.text)
                const prefix = root ? (mapChars(root, SUP_MAP) || root) : ""
                out += prefix + "√" + (body.length === 1 ? body : "(" + body + ")")
                continue
            }
            if (cmd === "pmod") {
                const g = readGroup(s, i)
                i = g.end
                out += " (mod " + renderMath(g.text) + ")"
                continue
            }
            if (/^(?:text|textbf|textit|textrm|mathrm|mathbf|mathit|mathcal|mathbb|mathsf|mathtt|operatorname|mathrel|mathbin|mathord|mathop|boxed|overline|underline|hat|tilde|bar|vec)$/.test(cmd)) {
                const g = readGroup(s, i)
                i = g.end
                out += renderMath(g.text)
                continue
            }
            if (Object.prototype.hasOwnProperty.call(MATH_SYMBOLS, cmd)) {
                out += MATH_SYMBOLS[cmd]
                continue
            }
            out += cmd
            continue
        }
        if (ch === "^" || ch === "_") {
            const g = readGroup(s, i + 1)
            i = g.end
            const inner = renderMath(g.text)
            const mapped = mapChars(inner, ch === "^" ? SUP_MAP : SUB_MAP)
            if (mapped) out += mapped
            else out += ch + (inner.length > 1 ? "(" + inner + ")" : inner)
            continue
        }
        if (ch === "{" || ch === "}") { i++; continue }
        out += ch
        i++
    }
    return out.split("\n").map(line => line.replace(/[ \t]+/g, " ").trim()).filter(Boolean).join("\n")
}

function codeSpan(text) {
    const ticks = text.indexOf("`") >= 0 ? "``" : "`"
    return ticks + (text.startsWith("`") || text.endsWith("`") ? " " + text + " " : text) + ticks
}

function formatDisplayMath(expr) {
    const rendered = renderMath(expr)
    if (!rendered) return ""
    const quoted = rendered.split("\n").map(line => "> " + codeSpan(line)).join("\n")
    return "\n\n" + quoted + "\n\n"
}

function formatInlineMath(expr) {
    const rendered = renderMath(expr)
    return rendered ? codeSpan(rendered) : ""
}

function transformMathInProse(part) {
    // 1. Display math: \[ ... \] and $$ ... $$
    part = part.replace(/\\\[([\s\S]*?)\\\]/g, (_, body) => formatDisplayMath(body))
    part = part.replace(/\$\$([\s\S]*?)\$\$/g, (_, body) => formatDisplayMath(body))
    // 2. Inline math: \( ... \)
    part = part.replace(/\\\(([\s\S]*?)\\\)/g, (_, body) => formatInlineMath(body))
    // 3. Inline math: $ ... $ (avoid currency like $100 or $5 - $10)
    part = part.replace(/(^|[^\\$])\$([^\s\n$](?:[^\n$]*?[^\s\n$\\])?)\$(?!\d)/g, (m, lead, body) => {
        if (/^\d+(?:[.,]\d+)?$/.test(body.trim())) return m
        return lead + formatInlineMath(body)
    })
    return part
}

// Do not let model output load HTML or remote images. Keep inline code literal.
function safeText(text) {
    text = text.split(/(`+[^`\n]+`+)/g).map((part, i) => {
        if (i % 2) return part
        const withMath = transformMathInProse(part)
        return withMath.split(/(`+[^`\n]+`+)/g).map((sub, j) => j % 2 ? sub :
            sub.replace(/</g, "&lt;").replace(/!\[/g, "&#33;[")).join("")
    }).join("")
    // Two trailing spaces preserve single line breaks in Markdown prose without
    // disturbing blank-line paragraph separators.
    return text.replace(/^(?!.*\|)(.*\S)[ \t]*\n(?!\n)/gm, "$1  \n")
}
