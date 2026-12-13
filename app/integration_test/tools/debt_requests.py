"""Return only classified debt requests from the demo server log."""

import json
import re
import sys
from urllib.parse import parse_qs, urlsplit

REQUEST = re.compile(r'\|\s*(GET|PUT|DELETE|POST)\s+"(/v1/debts[^"]*)"')


def signatures(lines, target):
    for line in lines:
        match = REQUEST.search(line)
        if not match:
            continue
        method, raw = match.groups()
        uri = urlsplit(raw)
        if uri.path not in ("/v1/debts", "/v1/debts/counterparty", "/v1/debts/term"):
            continue
        params = parse_qs(uri.query, keep_blank_values=True)
        side = next((s for s in ("customers", "suppliers") if params.get("side") == [s]), None)
        if method == "GET" and side:
            if uri.path == "/v1/debts/counterparty":
                if params == {"side": [side], "name": [target]}:
                    yield f"card/{side}"
                    continue
            elif uri.path == "/v1/debts":
                sort = next((s for s in ("amount", "name") if params.get("sort") == [s]), None)
                filt = next((f for f in ("all", "overdue") if params.get("filter") == [f]), None)
                expected = dict(side=[side], sort=[sort], filter=[filt],
                                hide_small=["0"], hide_advances=["0"], limit=["10"], offset=["0"])
                if "q" in params:
                    expected["q"] = [target.lower()]
                if sort and filt and params == expected:
                    yield f"list/{side}/{sort}/{filt}" + ("/search" if "q" in params else "")
                    continue
        yield "unexpected"


if __name__ == "__main__":
    with open(sys.argv[2], encoding="utf-8") as fixture:
        selected = json.load(fixture)["debts"]["customers"]["items"][0]["name"]
    with open(sys.argv[1], encoding="utf-8") as log:
        print(" ".join(signatures(log, selected)))
