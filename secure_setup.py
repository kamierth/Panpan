"""Offline provisioning. Run once with service stopped, after backup."""
import os, secrets, sqlite3, subprocess, tempfile
from pathlib import Path

os.umask(0o077)
home = Path.home()
sec = Path(os.getenv("PANPAN_SECURITY", home / ".config/panpan"))
data = home / ".local/share/panpan"
if not sqlite3.connect(":memory:").execute("PRAGMA cipher_version").fetchone():
    raise SystemExit("SQLCipher required. See README.")
if sec.exists() or data.exists():
    raise SystemExit("Existing installation detected. Refusing to overwrite.")
sec.mkdir(mode=0o700, parents=True)
data.mkdir(mode=0o700, parents=True)


def convert(source, target, name):
    password = secrets.token_hex(32)
    (sec / name).write_text(password)
    if source.exists():
        db = sqlite3.connect(source.as_uri() + "?mode=ro", uri=True)
    else:
        db = sqlite3.connect(":memory:")
    db.execute("ATTACH DATABASE ? AS encrypted KEY ?", (str(target), password))
    db.execute("SELECT sqlcipher_export('encrypted')").fetchall()
    version = db.execute("PRAGMA user_version").fetchone()[0]
    db.execute(f"PRAGMA encrypted.user_version={version}")
    db.close()
    # Reopen independently and compare all rows, including BLOBs.
    check = sqlite3.connect(target)
    check.execute(f"PRAGMA key='{password}'")
    if check.execute("PRAGMA integrity_check").fetchall() != [('ok',)]:
        raise RuntimeError("Integrity check failed")
    if source.exists():
        old = sqlite3.connect(source.as_uri() + "?mode=ro", uri=True)
        for table, in old.execute("SELECT name FROM sqlite_master WHERE type='table'"):
            query = 'SELECT * FROM "' + table.replace('"', '""') + '" ORDER BY rowid'
            count = 0
            for a, b in zip(old.execute(query), check.execute(query), strict=True):
                if a != b:
                    raise RuntimeError("Mismatch in " + table)
                count += 1
            print(table, count)
        old.close()
    check.close()


convert(Path(os.getenv("RELAY_DB", home / "relaychat.sqlite3")).resolve(), data / "chat.db", "chat.key")
convert(Path(os.getenv("RELAY_KEYS", home / ".relaychat-keys.sqlite3")).resolve(), data / "api.db", "api.key")


def openssl(*args):
    subprocess.run(["openssl", *args], cwd=sec, check=True)


with tempfile.TemporaryDirectory(dir=sec) as tmp:
    ca = Path(tmp) / "ca.key"
    ext = Path(tmp) / "extensions"
    ext.write_text("subjectAltName=IP:127.0.0.1,DNS:localhost\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\nbasicConstraints=critical,CA:FALSE\n")
    openssl("req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256",
            "-nodes", "-keyout", ca, "-out", "panpan-ca.crt", "-days", "3650",
            "-subj", "/CN=Panpan Local CA", "-addext", "basicConstraints=critical,CA:TRUE", "-addext", "keyUsage=critical,keyCertSign,cRLSign")
    openssl("req", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256", "-nodes",
            "-keyout", "server.key", "-out", "server.csr", "-subj", "/CN=127.0.0.1")
    openssl("x509", "-req", "-in", "server.csr", "-CA", "panpan-ca.crt",
            "-CAkey", ca, "-set_serial", "1", "-out", "server.crt", "-days", "365", "-extfile", ext)
(sec / "ready").touch()
