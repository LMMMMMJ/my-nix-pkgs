import copy
from migrate import contains_terminal, launch, layout, verify

sid = "00112233-4455-6677-8899-aabbccddeeff"
for status in ["working", "blocked", "unknown", "error"]:
    assert launch(dict(agent_status=status), "codex", sid) is None
p = dict(agent_status="idle")
assert launch(p, "codex", None) is None
assert launch(p, "codex", "--last") is None
assert launch(p, "codex", sid) == ["codex", "--no-daemon", "resume", sid]
assert launch(p, "claude", sid) == ["claude", "--resume", sid]
assert launch(p, "shell", None) == []
assert not verify(dict(state="finished"), "shell", None, "/")
plan = [dict(space_id="sp1", name="one", tabs=[
    dict(herdr_tab="tb1", name="work", panes=[{"from":"src", "cwd":"/a b"}])])]
old = {"spaces":[{"id":"other","tabs":[],"custom":True}]}
initial = copy.deepcopy(old)
assert layout(old, plan, {}) == initial
terms = {"src": {"address":"t1"}}
result = layout(old, plan, terms)
assert result["spaces"][0] == initial["spaces"][0]
tab = result["spaces"][1]["tabs"][0]
assert tab["root"]["children"][0]["content"]["terminal"] == "t1"
assert contains_terminal(tab["root"], "t1")
assert not contains_terminal(tab["root"], "t10")
tab["name"] = "manually renamed"
assert layout(copy.deepcopy(result), plan, terms) == result
print("PASS: session guards, layout, repeat runs and app edits")
