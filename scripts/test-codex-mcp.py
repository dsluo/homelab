import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import tomllib


def main():
    repo = Path(__file__).resolve().parent.parent
    config = tomllib.loads((repo / ".codex/config.toml").read_text())["mcp_servers"]
    servers = ("github", "kritika")

    with tempfile.TemporaryDirectory(prefix="codex-mcp-test-") as directory:
        checkout = Path(directory)
        shutil.copyfile(repo / ".mise.toml", checkout / ".mise.toml")
        bin_dir = checkout / "bin"
        bin_dir.mkdir()
        gh = bin_dir / "gh"
        gh.write_text("#!/bin/sh\nexec cat .github-token\n")
        gh.chmod(0o755)
        github_token = checkout / ".github-token"
        dotenv = checkout / ".env"
        github_token.write_text("synthetic-github\n")
        dotenv.write_text("KRITIKA_TOKEN=synthetic-kritika\n")

        env = {
            name: os.environ[name]
            for name in ("HOME", "PATH", "USER", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "MISE_DATA_DIR")
            if name in os.environ
        }
        env.update(
            PATH=f"{bin_dir}{os.pathsep}{env['PATH']}",
            GH_CONFIG_DIR=str(checkout / "gh-config"),
            MISE_CACHE_DIR=str(checkout / "mise-cache"),
            MISE_STATE_DIR=str(checkout / "mise-state"),
            MISE_TRUSTED_CONFIG_PATHS=str(checkout),
            MISE_EXEC_AUTO_INSTALL="false",
        )

        for name in servers:
            args = shlex.split(config[name]["http_headers_helper"])
            result = subprocess.run(args, cwd=checkout, env=env, capture_output=True, text=True)
            if result.returncode or json.loads(result.stdout) != {"Authorization": f"Bearer synthetic-{name}"}:
                raise SystemExit(f"{name}: helper failed with a synthetic credential")

        github_token.unlink()
        dotenv.write_text("")
        for name in servers:
            args = shlex.split(config[name]["http_headers_helper"])
            result = subprocess.run(args, cwd=checkout, env=env, capture_output=True, text=True)
            if result.returncode == 0 or result.stdout.strip():
                raise SystemExit(f"{name}: helper must fail without emitting a header when its credential is absent")

    print("GitHub and Kritika MCP credential checks passed.")


if __name__ == "__main__":
    main()
