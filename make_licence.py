#!/usr/bin/env python3
"""Makes PortHop Pro licence keys, signed offline with the publisher's Ed25519 key. No server is involved.

  python3 make_licence.py --key-only                   create the signing key once (~/.porthop-release/licence-signing-key.pem)
  python3 make_licence.py buyer@example.com            a key with a year of updates from today
  python3 make_licence.py buyer@example.com --until 2028-01-31

The private half never leaves ~/.porthop-release: back it up together with the update-signing key. The public half is
licence-key.pub in this folder; build.sh and windows/package-win.js put it into the apps. The key carries no email
address, only the first 32 hex characters of its SHA-256, so a key can be matched to a purchase without revealing it.
A key works on any number of computers; the licence terms ask for two at most.
"""
import base64, datetime, hashlib, json, os, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
KEY_DIR = os.path.expanduser("~/.porthop-release")
KEY = os.path.join(KEY_DIR, "licence-signing-key.pem")
PUB = os.path.join(HERE, "licence-key.pub")


def node(script, *args):
    return subprocess.run(["node", "-e", script, *args], capture_output=True, text=True, check=True).stdout


def ensure_key(key=KEY, pub_path=PUB):
    """Creates the signing key if there is none and keeps licence-key.pub matching it. True when licence-key.pub changed."""
    if not os.path.exists(key):
        os.makedirs(os.path.dirname(key), mode=0o700, exist_ok=True)
        node("const c=require('crypto'),fs=require('fs');const k=c.generateKeyPairSync('ed25519');"
             "fs.writeFileSync(process.argv[1],k.privateKey.export({format:'pem',type:'pkcs8'}),{mode:0o600})", key)
        print(f"Created the licence-signing key: {key}\nBack it up. Without it, no new licence keys can be made.")
    pub = node("const c=require('crypto'),fs=require('fs');process.stdout.write(c.createPublicKey(fs.readFileSync(process.argv[1]))"
               ".export({format:'der',type:'spki'}).subarray(12).toString('base64'))", key).strip()
    if os.path.exists(pub_path) and open(pub_path).read().strip() == pub:
        return False
    open(pub_path, "w").write(pub + "\n")
    return True


def b64url(data):
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


def make(email, until, issued=None, edition="pro", key=KEY):
    payload = json.dumps({"e": hashlib.sha256(email.strip().lower().encode()).hexdigest()[:32], "ed": edition,
                          "i": issued or datetime.date.today().isoformat(), "u": until, "v": 1},
                         separators=(",", ":"), sort_keys=True).encode()
    sig = node("const c=require('crypto'),fs=require('fs');process.stdout.write(c.sign(null,Buffer.from(process.argv[2],'base64'),"
               "c.createPrivateKey(fs.readFileSync(process.argv[1]))).toString('base64'))", key, base64.b64encode(payload).decode()).strip()
    return "PORTHOP-" + b64url(payload) + "." + b64url(base64.b64decode(sig))


def main():
    args = sys.argv[1:]
    changed = ensure_key()
    if "--key-only" in args:
        print("licence-key.pub is " + ("new: commit it, then build the apps." if changed else "up to date."))
        return
    emails = [a for a in args if "@" in a]
    if len(emails) != 1:
        sys.exit(__doc__)
    until = args[args.index("--until") + 1] if "--until" in args else (datetime.date.today() + datetime.timedelta(days=365)).isoformat()
    datetime.date.fromisoformat(until)
    print(make(emails[0], until))


if __name__ == "__main__":
    main()
