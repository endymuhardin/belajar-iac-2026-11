#!/usr/bin/env python3
"""Inventory dinamis Ansible dari `tofu output -json` di folder infra-do.

Grup:
  app -> vps-1 (Nginx + Express), diakses lewat IP publik
  db  -> vps-2 (PostgreSQL), diakses lewat IP privat dengan vps-1 sebagai jump host
"""
import json
import subprocess
import sys
from pathlib import Path

INFRA_DIR = Path(__file__).resolve().parents[2] / "infra-do"
# Host key disimpan per droplet ID (HostKeyAlias) di file milik proyek ini.
# IP privat dan publik bisa digunakan ulang oleh droplet lain setelah dibuat
# ulang; dengan alias per ID, droplet baru mendapat entri baru tanpa konflik.
KNOWN_HOSTS = Path(__file__).resolve().parents[1] / "known_hosts"
REQUIRED_OUTPUTS = [
    "vpc_ip_range",
    "vps1_public_ip",
    "vps1_private_ip",
    "vps2_private_ip",
    "vps1_id",
    "vps2_id",
]


def read_outputs():
    result = subprocess.run(
        ["tofu", f"-chdir={INFRA_DIR}", "output", "-json"],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        sys.exit(f"ERROR: tofu output gagal di {INFRA_DIR}:\n{result.stderr}")
    outputs = json.loads(result.stdout)
    missing = [k for k in REQUIRED_OUTPUTS if not outputs.get(k, {}).get("value")]
    if missing:
        sys.exit(
            f"ERROR: output tofu kosong atau tidak ada: {', '.join(missing)}. "
            f"Jalankan `tofu apply` di {INFRA_DIR}."
        )
    return {k: outputs[k]["value"] for k in REQUIRED_OUTPUTS}


def ssh_opts(droplet_id):
    return (
        f"-o StrictHostKeyChecking=accept-new -o UserKnownHostsFile={KNOWN_HOSTS} "
        f"-o HostKeyAlias=droplet-{droplet_id}"
    )


def build_inventory(o):
    if any(c.isspace() for c in str(KNOWN_HOSTS)):
        sys.exit(f"ERROR: path {KNOWN_HOSTS} mengandung spasi, tidak didukung opsi SSH")
    vps1_ssh = ssh_opts(o["vps1_id"])
    keepalive = "-o ServerAliveInterval=15 -o ServerAliveCountMax=4"
    jump = (
        f"-o ProxyCommand=\"ssh {vps1_ssh} {keepalive} "
        f"-W %h:%p root@{o['vps1_public_ip']}\""
    )
    return {
        "all": {"vars": {"vpc_cidr": o["vpc_ip_range"]}},
        "app": {"hosts": ["vps-1"]},
        "db": {"hosts": ["vps-2"]},
        "_meta": {
            "hostvars": {
                "vps-1": {
                    "ansible_host": o["vps1_public_ip"],
                    "ansible_ssh_common_args": vps1_ssh,
                    "private_ip": o["vps1_private_ip"],
                },
                "vps-2": {
                    "ansible_host": o["vps2_private_ip"],
                    "ansible_ssh_common_args": f"{ssh_opts(o['vps2_id'])} {jump}",
                    "private_ip": o["vps2_private_ip"],
                },
            }
        },
    }


def main():
    if len(sys.argv) == 2 and sys.argv[1] == "--list":
        print(json.dumps(build_inventory(read_outputs()), indent=2))
    elif len(sys.argv) == 3 and sys.argv[1] == "--host":
        # Semua hostvars sudah dikirim lewat _meta pada --list
        print("{}")
    else:
        sys.exit("Penggunaan: tofu.py --list | --host <hostname>")


if __name__ == "__main__":
    main()
