#!/usr/bin/env python3
"""Check Git's complete index without printing matched sensitive values.

This supplements Gitleaks with infrastructure identifier and file-type checks.
It inspects staged bytes, so unstaged cleanup cannot conceal an unsafe index.
"""
import ipaddress
from pathlib import PurePosixPath
import re
import subprocess
import sys


def forbidden_path(name):
    p = PurePosixPath(name)
    if any(part in {".terraform", ".aws", ".kube", "__pycache__"} for part in p.parts):
        return True
    if name.endswith(".example"):
        return False
    return (p.name in {"backend.hcl", "credentials", "kubeconfig", ".env"}
            or p.name.startswith((".env.", "id_rsa", "id_ed25519", "kubeconfig."))
            or ".tfstate" in p.name or ".local." in p.name
            or name.endswith((".tfplan", ".plan", ".tfvars", ".tfvars.json", ".backend.hcl",
                              ".pem", ".key", ".p12", ".pfx", ".log", ".pyc")))


RULES = {
    "AWS resource identifier": r"\b(?:vpc|subnet|sg|sgr|eice|eni|ami|i)-[0-9a-f]{8,17}\b",
    "Identity Center identifier": r"\bssoins-[0-9a-f]{16}\b|\bd-[0-9a-f]{10}\b",
    "AWS connection/group UUID": r"\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b",
    "EKS endpoint": r"\b[0-9A-Fa-f]{32}\.[a-z0-9]+\.[a-z0-9-]+\.eks\.amazonaws\.com\b",
    "local home path": r"/(?:Users|home)/[A-Za-z0-9_.-]+/",
    "AWS access key": r"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b",
    "private key": r"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----",
    "GitHub token": r"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b",
}


def inspect(name, data):
    issues = []
    if forbidden_path(name):
        issues.append("forbidden file type")
    if b"\x00" in data:
        return issues + ["unexpected binary file"]
    text = data.decode("utf-8", errors="replace")
    for label, pattern in RULES.items():
        if re.search(pattern, text):
            issues.append(label)
    accounts = re.findall(r"(?<![A-Za-z0-9])\d{12}(?![A-Za-z0-9])", text)
    if any(account != "123456789012" for account in accounts):
        issues.append("non-example AWS account ID")
    for raw in re.findall(r"(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])", text):
        try:
            address = ipaddress.ip_address(raw)
        except ValueError:
            continue
        if address.is_global:
            issues.append("public IP address (use a documentation address in examples)")
            break
    return issues


def main():
    entries = subprocess.check_output(["git", "ls-files", "--stage", "-z"]).split(b"\0")
    failures = []
    count = 0
    for entry in filter(None, entries):
        meta, raw_name = entry.split(b"\t", 1)
        mode, oid, stage = meta.split()
        name = raw_name.decode()
        count += 1
        if mode not in {b"100644", b"100755"} or stage != b"0":
            failures.append((name, ["symlink, submodule or unmerged index entry"]))
            continue
        data = subprocess.check_output(["git", "cat-file", "blob", oid.decode()])
        issues = inspect(name, data)
        if issues:
            failures.append((name, issues))
    for name, issues in failures:
        print(f"BLOCKED {name}: {', '.join(issues)}", file=sys.stderr)
    if not count:
        print("No staged/tracked files to inspect. Run git add first.", file=sys.stderr)
        return 1
    if failures:
        return 1
    print(f"Publication checks passed for {count} index files; run Gitleaks as well.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
