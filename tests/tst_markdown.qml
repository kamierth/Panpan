import QtQuick
import QtTest
import "../client/qml/components"
import "../client/qml/components/ChatMarkdown.js" as Markdown

Item {
    width: 640
    height: 480
    MessageDelegate {
        id: message
        width: parent.width
        index: 0
        msgId: "1"
        msgKind: "ai"
        senderName: "Panpan"
        senderColor: "blue"
        senderAvatar: "P"
        msgTime: "12:00"
        rawText: ""
        targetRole: ""
        segments: []
        isOwn: false
        groupedWithPrev: false
        groupedWithNext: false
    }

    TestCase {
        name: "Markdown"
        when: windowShown
        function test_streaming() {
            message.msgKind="ai"
            message.streaming=true
            message.rawText="## 标题\n\n**重点"
            verify(message.markdown)
            compare(message.parts.length,1)
            compare(message.parts[0].content,"## 标题\n\n**重点**")
            message.rawText+="**\n\n```cpp\nint a = 1;\n``"
            tryVerify(()=>message.height>100)
            compare(message.parts[1].type,"code")
            compare(message.parts[1].content,"int a = 1;")
            message.rawText+="`\n\n使用 `a"
            compare(message.parts[2].content,"使用 `a`")
            message.rawText+="`"
            const preview=JSON.stringify(message.parts)
            message.streaming=false
            compare(JSON.stringify(message.parts),preview)
        }
        function test_fences() {
            let parts = Markdown.blocks("开头\r\n````cpp\r\n  a < b\r\n```\r\n````\r\n结尾")
            compare(parts.length,3)
            compare(parts[1].lang,"cpp")
            compare(parts[1].content,"  a < b\n```")
            compare(Markdown.blocks("~~~js\nx")[0].content,"x")
        }
        function test_markup() {
            let escaped = Markdown.safeText("<img src='x'> ![pic](x) `a < b`")
            verify(!escaped.includes("<img"))
            verify(!escaped.includes("!["))
            verify(escaped.includes("`a < b`"))
            message.rawText = "## 标题\n\n**重点**\n\n- 第一项\n- 第二项\n\n> 引用\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n```cpp\nreturn 0;\n```"
            tryVerify(()=>message.height>120)
            compare(message.parts.length,2)
            compare(message.parts[0].type,"markdown")
            compare(message.parts[1].type,"code")
            verify(message.hasCodeSegment)
            message.width=330
            verify(message.resolvedBubbleWidth<=246)
            message.msgKind="human"
            verify(!message.markdown)
            verify(!message.hasCodeSegment)
        }
        function test_math() {
            const sample = "若给整个区间加 `v`，则：\n\\[\nsum[p] \\mathrel{+}= v \\times len\n\\]\n同时 \\(lazy[p] \\le 2^n\\) 且 $\\frac{a+b}{2} \\ge \\sqrt{x}$，价格 $100 不变。"
            const rendered = Markdown.safeText(sample)
            verify(rendered.includes("> `sum[p] += v × len`"))
            verify(!rendered.includes("\\mathrel"))
            verify(!rendered.includes("\\times"))
            verify(rendered.includes("`lazy[p] ≤ 2ⁿ`"))
            verify(rendered.includes("`(a+b) / 2 ≥ √x`"))
            verify(rendered.includes("$100"))
        }
    }
}
