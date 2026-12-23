"""Print BattleNetPrograms.json from a Battle.net installation's public catalog.

Run with the path to the Windows user's AppData/Local/Battle.net directory.
Review the diff before replacing the bundled file. Peat only needs the ID pairs.
"""

import json
import re
import sqlite3
import sys
from pathlib import Path


def programs(directory):
    def fragment(key):
        if not re.fullmatch(r"[a-f0-9]{32}", key):
            raise ValueError("Invalid catalog file name")
        path = directory / "Cache" / key[:2] / key[2:4] / key
        return json.loads(path.read_bytes())

    url = (directory / "CachedData.db").resolve().as_uri() + "?mode=ro"
    with sqlite3.connect(url, uri=True) as db:
        (digest,) = db.execute(
            "SELECT digest_hash FROM catalog_cache WHERE component = 'PUB' ORDER BY version DESC LIMIT 1"
        ).fetchone()
    result = {}
    for item in fragment(digest)["fragments"]:
        if "encrypted_hash" in item:  # Public entries only.
            continue
        part = fragment(item["hash"])
        if not part.get("installs"):
            continue
        products = {p["id"]: p["base"] for p in part.get("products", [])}
        for product_id, base in products.items():
            # One family can have separate launcher targets, e.g. WoW and WoWC.
            # Never assign a family's default command to all its beta or PTR builds.
            edition = base.get("default_product_type")
            if not edition:
                continue
            family = products.get(base.get("real_product_id", product_id), {})
            target = family.get("types", {}).get(edition, {})
            uid = target.get("uid", family.get("uid", "")).lower()
            install = part["installs"].get(uid, {})
            code = install.get("tact_product")
            if not code or any(x.get("deprecated") for x in (base, target, install)):
                continue
            if not re.fullmatch(r"[A-Za-z0-9]+", product_id) or not re.fullmatch(r"[a-z0-9_]+", code):
                raise ValueError(f"Unexpected Battle.net identifiers {code!r}, {product_id!r}")
            if result.setdefault(code, product_id) != product_id:
                raise ValueError(f"Conflicting launch targets for {code}")
    if not result:
        raise ValueError("The public catalog contains no launch targets")
    return result


if __name__ == "__main__":
    print(json.dumps(programs(Path(sys.argv[1])), indent=2, sort_keys=True))
