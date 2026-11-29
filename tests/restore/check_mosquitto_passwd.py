#!/usr/bin/env python3
"""Check that plaintext MQTT passwords in an env file match a Mosquitto password file.

Why this exists: the 25 Nov 2026 restore drill compared passwords with Python's `crypt` module.
`crypt` cannot verify Mosquitto hashes:
  * `$7$` is Mosquitto's PBKDF2-HMAC-SHA512 format (libxcrypt reads `$7$` as scrypt), and
  * `$6$` is Mosquitto's own salted SHA-512, not glibc's sha512-crypt.
So `crypt` reports a mismatch even for the correct password. This script implements both
Mosquitto formats directly and reports an unknown format as UNSUPPORTED, never as a mismatch.

Usage:
    python3 tests/restore/check_mosquitto_passwd.py --passwd PATH --env PATH [--env PATH ...]
    python3 tests/restore/check_mosquitto_passwd.py --self-test

Env variable names follow docker/mosquitto/scripts/gen-passwd.sh: MQTT_<ACCOUNT>_PASSWORD with
the account upper-cased and '-' replaced by '_' (MQTT_SZCZ_TEMP_01_PASSWORD, MQTT_TELEGRAF_PASSWORD);
test-observer uses MQTT_OBSERVER_PASSWORD. Output contains account names and results only,
never passwords or hashes. Exit 0 when every checked account matches, 1 otherwise, 2 on usage errors.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import os
import sys
from pathlib import Path

PBKDF2_KEY_LENGTH = 64  # Mosquitto stores the full SHA-512 output


def env_var_for(account: str) -> str:
    """Map a Mosquitto account name to the env variable written by gen-passwd.sh."""
    if account == "test-observer":
        return "MQTT_OBSERVER_PASSWORD"
    return "MQTT_" + account.upper().replace("-", "_") + "_PASSWORD"


def read_env(paths: list[Path]) -> dict[str, str]:
    """Parse simple KEY=VALUE files; later files override earlier ones."""
    values: dict[str, str] = {}
    for path in paths:
        for raw in path.read_text(encoding="utf-8").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            key = key.strip()
            if key.startswith("export "):
                key = key[len("export "):].strip()
            value = value.strip()
            if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                value = value[1:-1]
            values[key] = value
    return values


def read_passwd(path: Path) -> dict[str, str]:
    """Return {account: stored_hash} from a Mosquitto password file."""
    entries: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or ":" not in line:
            continue
        account, stored = line.split(":", 1)
        entries[account] = stored
    return entries


def verify(password: str, stored: str) -> str:
    """Return MATCH, MISMATCH or UNSUPPORTED for one stored Mosquitto hash."""
    parts = stored.split("$")
    try:
        if stored.startswith("$7$") and len(parts) == 5:
            # $7$<iterations>$<base64 salt>$<base64 PBKDF2-HMAC-SHA512>
            iterations = int(parts[2])
            salt = base64.b64decode(parts[3])
            expected = base64.b64decode(parts[4])
            actual = hashlib.pbkdf2_hmac("sha512", password.encode(), salt, iterations, len(expected))
        elif stored.startswith("$6$") and len(parts) == 4:
            # $6$<base64 salt>$<base64 SHA-512(password + salt)>
            salt = base64.b64decode(parts[2])
            expected = base64.b64decode(parts[3])
            actual = hashlib.sha512(password.encode() + salt).digest()
        else:
            return "UNSUPPORTED"
    except (ValueError, TypeError):
        return "UNSUPPORTED"
    return "MATCH" if hmac.compare_digest(actual, expected) else "MISMATCH"


def check(passwd: Path, envs: list[Path], accounts: list[str] | None) -> int:
    hashes = read_passwd(passwd)
    env = read_env(envs)
    names = accounts or sorted(hashes)
    failures = 0
    for account in names:
        var = env_var_for(account)
        if account not in hashes:
            result = "NO_ACCOUNT"
        elif var not in env or not env[var]:
            result = f"NO_ENV ({var})"
        else:
            result = verify(env[var], hashes[account])
        if result != "MATCH":
            failures += 1
        print(f"{account}: {result}")
    print(f"Summary: {len(names) - failures} of {len(names)} accounts match")
    return 0 if failures == 0 else 1


def self_test() -> int:
    """Known-answer checks for both formats plus the 'unknown format' path."""
    salt = os.urandom(12)
    pbkdf2 = hashlib.pbkdf2_hmac("sha512", b"s3cret", salt, 101, PBKDF2_KEY_LENGTH)
    h7 = "$7$101$" + base64.b64encode(salt).decode() + "$" + base64.b64encode(pbkdf2).decode()
    h6 = "$6$" + base64.b64encode(salt).decode() + "$" + base64.b64encode(hashlib.sha512(b"hunter2" + salt).digest()).decode()
    cases = [
        (verify("s3cret", h7), "MATCH"),
        (verify("wrong", h7), "MISMATCH"),
        (verify("hunter2", h6), "MATCH"),
        (verify("wrong", h6), "MISMATCH"),
        (verify("x", "$argon2id$v=19$m=65536,t=3,p=4$abc$def"), "UNSUPPORTED"),
        (verify("x", "$7$notanumber$abc$def"), "UNSUPPORTED"),
        (env_var_for("SZCZ-TEMP-01"), "MQTT_SZCZ_TEMP_01_PASSWORD"),
        (env_var_for("telegraf"), "MQTT_TELEGRAF_PASSWORD"),
        (env_var_for("test-observer"), "MQTT_OBSERVER_PASSWORD"),
    ]
    failed = [(got, want) for got, want in cases if got != want]
    for got, want in failed:
        print(f"FAIL  expected {want}, got {got}")
    print(f"Self-test: {len(cases) - len(failed)} of {len(cases)} passed")
    return 1 if failed else 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--passwd", type=Path, help="Mosquitto password file")
    parser.add_argument("--env", type=Path, action="append", default=[], help="env file with MQTT_*_PASSWORD (repeatable)")
    parser.add_argument("--account", action="append", help="limit the check to these accounts (repeatable)")
    parser.add_argument("--self-test", action="store_true", help="run built-in known-answer tests and exit")
    args = parser.parse_args(argv)
    if args.self_test:
        return self_test()
    if not args.passwd or not args.env:
        parser.error("--passwd and at least one --env are required (or use --self-test)")
    return check(args.passwd, args.env, args.account)


if __name__ == "__main__":
    sys.exit(main())
