#!/usr/bin/env python3
"""Seeds the local chat backend with demo users, channels and messages through its REST API.

Calls are made with a server-side token signed with the app secret, as a backend would. Run it
again for more data: channel IDs are fixed, so it adds messages to the same channels.

    seed.py --key KEY --secret SECRET [--url http://127.0.0.1:3030] [--user luke_skywalker]
"""

import argparse
import base64
import hashlib
import hmac
import json
import random
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid

USERS = {
    "luke_skywalker": "Luke Skywalker",
    "leia_organa": "Leia Organa",
    "han_solo": "Han Solo",
    "lando_calrissian": "Lando Calrissian",
    "chewbacca": "Chewbacca",
    "obi-wan_kenobi": "Obi-Wan Kenobi",
}

CHANNELS = [
    ("rebel-base", "Rebel Base", ["leia_organa", "han_solo", "chewbacca"]),
    ("millennium-falcon", "Millennium Falcon", ["han_solo", "chewbacca", "lando_calrissian"]),
    ("jedi-training", "Jedi Training", ["obi-wan_kenobi"]),
    ("cloud-city", "Cloud City", ["lando_calrissian", "leia_organa"]),
]

MESSAGES = [
    "The briefing starts in ten minutes",
    "Has anyone seen the droids?",
    "Remember the hyperdrive needs a new motivator",
    "Meet at the hangar after the briefing",
    "I have a bad feeling about this",
    "The shield generator is on the forest moon",
    "Search the outer rim for the fleet",
    "Training continues at dawn, bring your lightsaber",
    "Cloud City has a new tibanna gas shipment",
    "Never tell me the odds",
    "The Falcon made the Kessel Run in under twelve parsecs",
    "Patrol report: nothing on the long range scanners",
]


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def server_token(secret):
    header = b64(json.dumps({"alg": "HS256", "typ": "JWT"}).encode())
    payload = b64(json.dumps({"server": True}).encode())
    signature = hmac.new(secret.encode(), f"{header}.{payload}".encode(), hashlib.sha256).digest()
    return f"{header}.{payload}.{b64(signature)}"


def call(args, method, path, body=None, query=""):
    req = urllib.request.Request(
        f"{args.url.rstrip('/')}{path}?api_key={args.key}{query}",
        data=None if body is None else json.dumps(body).encode(),
        method=method,
        headers={
            "Authorization": server_token(args.secret),
            "stream-auth-type": "jwt",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            return json.loads(resp.read() or b"{}")
    except urllib.error.HTTPError as err:
        sys.exit(f"{method} {path} failed with {err.code}: {err.read().decode()[:300]}")
    except urllib.error.URLError as err:
        sys.exit(f"cannot reach {args.url}: {err.reason}. Is the chat server running?")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--url", default="http://127.0.0.1:3030", help="the chat API (not the proxy)")
    parser.add_argument("--key", required=True, help="API key of the local app")
    parser.add_argument("--secret", required=True, help="API secret of the local app")
    parser.add_argument("--user", default="luke_skywalker", help="the user the app signs in as; joins every channel")
    parser.add_argument("--messages", type=int, default=6, help="messages to add to each channel")
    args = parser.parse_args()

    users = dict(USERS)
    users.setdefault(args.user, args.user.replace("_", " ").title())
    # Only create missing users, so a profile the app already set (name, avatar) is kept.
    lookup = json.dumps({"filter_conditions": {"id": {"$in": list(users)}}, "limit": 100})
    found = call(args, "GET", "/users", query="&payload=" + urllib.parse.quote(lookup))
    existing = {u["id"] for u in found.get("users", [])}
    missing = {uid: {"id": uid, "name": name} for uid, name in users.items() if uid not in existing}
    if missing:
        call(args, "POST", "/users", {"users": missing})
    print(f"Created {len(missing)} users, {len(existing)} already existed")

    for cid, name, members in CHANNELS:
        everyone = sorted({args.user, *members})
        call(args, "POST", f"/channels/messaging/{cid}/query", {
            "data": {"name": name, "created_by_id": args.user, "members": everyone},
        })
        call(args, "POST", f"/channels/messaging/{cid}", {"add_members": everyone})
        for text in random.sample(MESSAGES, min(args.messages, len(MESSAGES))):
            call(args, "POST", f"/channels/messaging/{cid}/message", {
                "message": {"id": str(uuid.uuid4()), "text": text, "user_id": random.choice(everyone)},
            })
        print(f"messaging:{cid}: {len(everyone)} members, {args.messages} new messages")

    dm_peer = "leia_organa" if args.user != "leia_organa" else "han_solo"
    dm = call(args, "POST", "/channels/messaging/query", {
        "data": {"created_by_id": args.user, "members": [args.user, dm_peer]},
    })
    dm_cid = dm.get("channel", {}).get("id")
    if dm_cid:
        call(args, "POST", f"/channels/messaging/{dm_cid}/message", {
            "message": {"text": "Can you check the briefing notes?", "user_id": dm_peer},
        })
        print(f"messaging:{dm_cid}: direct message with {dm_peer}")


if __name__ == "__main__":
    main()
