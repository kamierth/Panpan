"""Local Edge integration test. --ai sends one real, billable question."""
import argparse
import math
import time
import uuid
from playwright.sync_api import sync_playwright

parser = argparse.ArgumentParser()
parser.add_argument("--ai", action="store_true")
parser.add_argument("--messages", type=int, default=30)
parser.add_argument("--rate", type=float, default=5)
args = parser.parse_args()
assert 1 <= args.messages <= 1500 and 0 < args.rate <= 20
room = "演示" + uuid.uuid4().hex[:8]
errors = []

def join(browser, name, width):
    page = browser.new_page(viewport={"width": width, "height": 850})
    page.set_default_timeout(5000)
    page.on("pageerror", lambda err: errors.append(str(err)))
    page.goto("http://127.0.0.1:8090/")
    page.fill("#joinName", name)
    page.fill("#joinRoom", room)
    page.click("#joinBtn")
    page.wait_for_selector("#chatView")
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    return page

def send(page, text):
    page.fill("#messageInput", text)
    page.press("#messageInput", "Enter")

with sync_playwright() as pw:
    browser = pw.chromium.launch(channel="msedge")
    a = join(browser, "小林", 1440)
    b = join(browser, "小周", 390)
    send(a, "你好，欢迎来到轻聊")
    b.get_by_text("你好，欢迎来到轻聊", exact=True).first.wait_for()
    a.click("#addRoleBtn")
    a.fill("#roleName", "答辩考官")
    a.fill("#rolePrompt", "只回答四个汉字：验证成功")
    a.click("#roleSaveBtn")
    a.locator("#roleList").get_by_text("答辩考官", exact=True).first.wait_for()
    if args.ai:
        a.click("#modeAsk")
        a.locator("#roleSelect").select_option(label="答辩考官")
        send(a, "请按角色要求回复")
        send(b, "等待期间正常发言")
        a.get_by_text("等待期间正常发言", exact=True).first.wait_for()
        b.locator("#messageList").get_by_text("验证成功").first.wait_for(timeout=75000)
        a.click("#modeChat")
        print("PASS real AI and concurrent human chat")
    b.evaluate(r"""() => {
      window.times = {};
      new MutationObserver(rs => {
        for(const r of rs) for(const n of r.addedNodes) {
          const m = /RCB(\d+)_/.exec(n.textContent || '');
          if (m) window.times[m[1]] ??= Date.now();
        }
      }).observe(document.querySelector('#messageList'),{childList:true,subtree:true});
    }""")
    sent = []
    start = time.monotonic()
    for i in range(args.messages):
        time.sleep(max(0, start + i / args.rate - time.monotonic()))
        a.fill("#messageInput", f"RCB{i}_".ljust(200, "测"))
        sent.append(time.time_ns() // 1000000)
        a.press("#messageInput", "Enter")
    b.wait_for_function("n => Object.keys(window.times).length >= n", arg=args.messages)
    seen = b.evaluate("window.times")
    ms = sorted(seen[str(i)] - t for i, t in enumerate(sent))
    print("Edge", browser.version, "keydown request to peer DOM, ms", len(ms),
          "P50/P95/P99/max", [ms[math.ceil(p*len(ms))-1] for p in (.5,.95,.99,1)])
    assert not errors, errors
    browser.close()
