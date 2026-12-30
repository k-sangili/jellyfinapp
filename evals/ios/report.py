#!/usr/bin/env python3
"""Turns a finished UI eval into a short summary and build/ui-eval/report.html."""
import glob, html, json, os, subprocess, sys

out = sys.argv[1]
raw = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", f"{out}/result.xcresult"], capture_output=True, text=True).stdout
if not raw: sys.exit(f"No results: the build or launch failed. See {out}/log.txt")
tests = []


def walk(n, suite=""):
    if n.get("nodeType") == "Test Suite": suite = n["name"]
    if n.get("nodeType") == "Test Case":
        msgs = []
        def fails(c):
            if c.get("nodeType") == "Failure Message": msgs.append(c["name"])
            for k in c.get("children", []): fails(k)
        fails(n)
        tests.append((suite, n["name"], n.get("result"), msgs))
    for c in n.get("children", []): walk(c, suite)


for n in json.loads(raw).get("testNodes", []): walk(n)
screens = [json.load(open(f)) for f in sorted(glob.glob(f"{out}/screens/*.json")) if not os.path.basename(f).startswith("failure--")]
flaky = [f"{t[0]}/{t[1]}" for t in tests if t[2] == "Passed" and t[3]]
bad = [t for t in tests if t[2] != "Passed"]
clean = [s for s in screens if not s["problems"]]
if not tests: sys.exit("No tests ran.")
print(f"Tests: {len(tests) - len(bad)} of {len(tests)} passed. Screens: {len(clean)} of {len(screens)} without problems.")
if flaky: print("Passed only on the second try:", ", ".join(flaky))
for s, n, _, msgs in bad:
    print(f"\n{s}/{n}")
    for m in dict.fromkeys(msgs): print("  -", m[:300])

e = html.escape
rows = "".join(f"<tr class={'ok' if r == 'Passed' else 'bad'}><td>{e(s)}</td><td>{e(n)}</td><td>{e(r or '')}</td><td>{'<br>'.join(e(m) for m in dict.fromkeys(ms))}</td></tr>" for s, n, r, ms in sorted(tests, key=lambda t: (t[2] == "Passed", t[0])))
cards = "".join(f"<figure class={'bad' if s['problems'] else 'ok'}><img loading=lazy src='screens/{e(s['image'])}'><figcaption><b>{e(s['screen'])}</b> {e(s['config'])}"
                + "".join(f"<p>{e(p)}</p>" for p in s["problems"]) + "</figcaption></figure>" for s in sorted(screens, key=lambda s: (not s["problems"], s["screen"], s["config"])))
open(f"{out}/report.html", "w").write(f"""<!doctype html><meta charset=utf-8><title>Lumijelly UI eval</title><style>
body{{font:15px -apple-system,sans-serif;margin:24px;color:#222}}table{{border-collapse:collapse;width:100%}}td{{border-bottom:1px solid #ddd;padding:6px;vertical-align:top}}
.bad td:nth-child(3),.bad p{{color:#b00020}}.ok td:nth-child(3){{color:#1a7f37}}.grid{{display:flex;flex-wrap:wrap;gap:16px}}figure{{margin:0;width:230px}}img{{width:100%;border:3px solid #ddd;border-radius:8px}}
figure.bad img{{border-color:#b00020}}p{{margin:4px 0}}</style><h1>Lumijelly UI eval</h1><p>{len(tests) - len(bad)} of {len(tests)} tests passed. {len(clean)} of {len(screens)} screens had no problems.</p>
<h2>Tests</h2><table>{rows}</table><h2>Screens</h2><div class=grid>{cards}</div>""")
print(f"\nReport: {out}/report.html")
