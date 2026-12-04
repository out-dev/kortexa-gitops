from typing import Literal
import os
from pathlib import Path
import subprocess


def find_repo():
    for location in (Path(__file__).resolve(), Path.cwd()):
        for directory in (location, *location.parents):
            if (directory / "setup-cli" / "pyproject.toml").is_file():
                return directory
    raise ValueError("Run kortexa-gitops-setup from a kortexa-gitops checkout.")


Server = Literal["ubuntu-16gb-hel1-2", "ubuntu-4gb-nbg1-1"]
ADDRESSES = {"ubuntu-16gb-hel1-2": "77.42.10.205", "ubuntu-4gb-nbg1-1": "128.140.70.37"}


def selected_server():
    server = os.environ.get("KORTEXA_ENVIRONMENT")
    if server not in ADDRESSES:
        raise ValueError("Select a Hetzner server with --environment SERVER.")
    return server


def run(command, **options):
    return subprocess.run(command, check=True, **options)


SECRET_ENV_KEYS = {
    "HETZNER_SECRET",
    "HCLOUD_TOKEN",
    "PGUSER",
    "PGPASSWORD",
}


def tool_environment():
    return {
        key: value
        for key, value in os.environ.items()
        if key not in SECRET_ENV_KEYS and not key.startswith("TF_VAR_")
    }


def tool(repo, name, args, *, env=None, **options):
    if env is None:
        env = tool_environment()
    return run([name, *args], cwd=repo, env=env, **options)
