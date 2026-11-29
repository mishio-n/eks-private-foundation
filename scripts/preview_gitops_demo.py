#!/usr/bin/env python3
"""Preview the GitOps Service through the IP-restricted EKS public API."""

import argparse
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--account-id", required=True, help="Expected AWS account ID")
    parser.add_argument("--role-name", default="PlatformEksAdmin")
    parser.add_argument("--profile", default="eks-dev")
    parser.add_argument("--region", default="ap-northeast-1")
    parser.add_argument("--cluster", default="agent-platform-dev")
    parser.add_argument("--port", type=int, default=18080)
    args = parser.parse_args()
    if not 1024 <= args.port <= 65535:
        parser.error("Use a port between 1024 and 65535.")
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", args.port))

    env = dict(os.environ, AWS_PROFILE=args.profile, AWS_REGION=args.region, AWS_PAGER="")
    aws = ["aws", "--profile", args.profile, "--region", args.region]

    def aws_json(*command):
        return json.loads(subprocess.check_output([*aws, *command, "--output", "json"], env=env))

    identity = aws_json("sts", "get-caller-identity")
    if identity["Account"] != args.account_id or f":assumed-role/{args.role_name}/" not in identity["Arn"]:
        raise RuntimeError("AWS account or assumed role does not match the requested account/role.")
    cluster = aws_json("eks", "describe-cluster", "--name", args.cluster)["cluster"]
    if not cluster["resourcesVpcConfig"]["endpointPublicAccess"]:
        raise RuntimeError("Public API access is disabled. Enable access for your source IPv4 /32 in the foundation configuration first.")

    def stop(_signum, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    with tempfile.TemporaryDirectory(prefix="eks-demo-preview-") as directory:
        kubeconfig = Path(directory) / "config"
        kubeconfig.write_text(json.dumps({
            "apiVersion": "v1", "kind": "Config",
            "clusters": [{"name": "preview", "cluster": {
                "server": cluster["endpoint"],
                "certificate-authority-data": cluster["certificateAuthority"]["data"],
            }}],
            "users": [{"name": "preview", "user": {"exec": {
                "apiVersion": "client.authentication.k8s.io/v1beta1", "command": "aws",
                "args": ["--profile", args.profile, "--region", args.region, "eks", "get-token",
                         "--cluster-name", args.cluster, "--output", "json"],
                "interactiveMode": "Never",
            }}}],
            "contexts": [{"name": "preview", "context": {"cluster": "preview", "user": "preview"}}],
            "current-context": "preview",
        }))
        kubeconfig.chmod(0o600)
        kubectl = ["kubectl", "--kubeconfig", str(kubeconfig)]
        forward = None
        try:
            result = subprocess.run([*kubectl, "--request-timeout=15s", "get", "--raw=/version"],
                                    env=env, capture_output=True, text=True)
            if result.returncode:
                raise RuntimeError("Kubernetes API connection failed. Check the allowed source IP and AWS login.\n"
                                   + result.stderr.strip())
            forward = subprocess.Popen([*kubectl, "-n", "gitops-demo", "port-forward",
                "--address", "127.0.0.1", "service/gitops-demo", f"{args.port}:80"], env=env)
            url = f"http://127.0.0.1:{args.port}/"
            opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
            for _ in range(30):
                if forward.poll() is not None:
                    raise RuntimeError("Port forwarding exited before becoming ready.")
                try:
                    with opener.open(url, timeout=1) as response:
                        body = response.read().decode()
                        if response.status != 200 or "GitOps deployment succeeded" not in body:
                            raise RuntimeError("The preview did not return the expected GitOps demo response.")
                    break
                except (urllib.error.URLError, TimeoutError):
                    time.sleep(1)
            else:
                raise RuntimeError("The preview did not become ready within 30 attempts.")
            print(f"Preview: {url} — press Ctrl+C to stop.", flush=True)
            print(body, flush=True)
            while forward.poll() is None:
                time.sleep(1)
            raise RuntimeError("Port forwarding stopped. Run this script again to reconnect.")
        except KeyboardInterrupt:
            print("\nStopping local preview.", flush=True)
        finally:
            if forward is not None:
                if forward.poll() is None:
                    forward.terminate()
                try:
                    forward.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    forward.kill()
                    forward.wait()


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error)) from error
