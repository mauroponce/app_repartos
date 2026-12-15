#!/usr/bin/env python3
"""Disposable Git remote and service doubles for the stable deploy command."""
import fcntl
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def run(args, *, cwd=None, env=None, ok=True):
    result = subprocess.run(args, cwd=cwd, env=env, text=True, capture_output=True, timeout=120)
    if (result.returncode == 0) != ok:
        raise AssertionError(f"unexpected exit {result.returncode}: {args}\n{result.stdout}\n{result.stderr}")
    return result


with tempfile.TemporaryDirectory(prefix="rutahoy-deploy-test-") as directory:
    base = Path(directory)
    source, remote, target = base / "source", base / "origin.git", base / "server"
    source.mkdir()
    run(["git", "init", "-q", "-b", "main"], cwd=source)
    run(["git", "config", "user.name", "RutaHoy Test"], cwd=source)
    run(["git", "config", "user.email", "test@example.invalid"], cwd=source)
    (source / ".ruby-version").write_text("3.4.13\n")
    (source / "Gemfile.lock").write_text("fixture lock\n")
    (source / "bin").mkdir()
    rails = source / "bin/rails"
    rails.write_text("""#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  assets:precompile)
    [[ "${TEST_FAIL_ASSETS:-0}" != 1 ]] || exit 7
    mkdir -p public/assets
    printf '{}\\n' > public/assets/.manifest.json
    asset=application-initial.css
    [[ ! -f version.txt ]] || asset=application-second.css
    printf 'css\\n' > "public/assets/$asset"
    ;;
  db:prepare) [[ "${TEST_FAIL_MIGRATION:-0}" != 1 ]] || exit 8;;
  db:abort_if_pending_migrations|runner) :;;
  *) exit 9;;
esac
""")
    rails.chmod(0o755)
    jobs = source / "bin/jobs-healthy"
    jobs.write_text("#!/usr/bin/env bash\n[[ \"${TEST_FAIL_JOBS:-0}\" != 1 ]]\n")
    jobs.chmod(0o755)
    run(["git", "add", "."], cwd=source)
    run(["git", "commit", "-qm", "initial"], cwd=source)
    run(["git", "clone", "--bare", "-q", str(source), str(remote)])

    for path in (target / "releases", target / "shared/storage/files", target / "shared/storage/routing", target / "shared/ruby/3.4.13/bin"):
        path.mkdir(parents=True, exist_ok=True)
    map_file = target / "shared/storage/routing/current/region.osrm"
    map_file.parent.mkdir()
    map_file.write_text("persistent map fixture\n")
    commands = target / "shared/ruby/3.4.13/bin"
    for name, content in {
        "ruby": "#!/usr/bin/env bash\nprintf 'ruby 3.4.13 (fixture)\\n'\n",
        "bundle": "#!/usr/bin/env bash\nexit 0\n",
        "psql": "#!/usr/bin/env bash\nprintf '%s\\n' \"${TEST_DB_TABLES:-0}\"\n",
        "curl": "#!/usr/bin/env bash\n[[ \"${TEST_FAIL_HEALTH:-0}\" != 1 || \"$*\" != *127.0.0.1:3000/up* ]]\n",
    }.items():
        path = commands / name
        path.write_text(content)
        path.chmod(0o755)
    control = base / "control"
    control.write_text("""#!/usr/bin/env bash
if [[ "$*" == 'systemctl is-active --quiet rutahoy-jobs.service' ]]; then [[ -f "$TEST_EVENTS.jobs" ]]; exit; fi
printf '%s\\n' "$*" >> "$TEST_EVENTS"
if [[ "${TEST_FAIL_BACKUP:-0}" == 1 && "$1" == /usr/local/sbin/rutahoy-predeploy-backup ]]; then exit 10; fi
if [[ "${TEST_FAIL_START:-0}" == 1 && "$*" == 'systemctl start rutahoy-web.service' ]]; then exit 11; fi
if [[ "$*" == 'systemctl start rutahoy-jobs.service' ]]; then touch "$TEST_EVENTS.jobs"; fi
if [[ "$*" == 'systemctl stop rutahoy-jobs.service' ]]; then rm -f "$TEST_EVENTS.jobs"; fi
exit 0
""")
    control.chmod(0o755)
    config = base / "rails.env"
    config.write_text("APP_HOST=test.invalid\nDATABASE_URL=postgresql://fixture/unused\n")
    events = base / "events"
    events.write_text("")
    env = {**os.environ, "RUTAHOY_TEST_MODE": "1", "RUTAHOY_TEST_ROOT": str(target),
           "RUTAHOY_TEST_ENV": str(config), "RUTAHOY_TEST_REMOTE": str(remote),
           "RUTAHOY_TEST_CONTROL": str(control), "RUTAHOY_MIN_FREE_KB": "1", "TEST_EVENTS": str(events)}

    def deploy(extra=None, ok=True):
        return run([str(ROOT / "bin/rutahoy-deploy")], env={**env, **(extra or {})}, ok=ok)

    def sha():
        return run(["git", "rev-parse", "HEAD"], cwd=source).stdout.strip()

    def active():
        return (target / "current/.rutahoy-sha").read_text().strip()

    first = sha()
    deploy({"TEST_DB_TABLES": "1"}, ok=False)
    assert not (target / "current").exists()
    deploy()
    assert active() == first
    assert (target / "current/storage/files").resolve() == (target / "shared/storage/files").resolve()
    assert (target / "current/storage/routing").resolve() == (target / "shared/storage/routing").resolve()
    assert (target / "current/storage/routing/current/region.osrm").read_text() == "persistent map fixture\n"
    transition_target = base / "transition-server"
    for path in (transition_target / "releases", transition_target / "shared/storage/files", transition_target / "shared/storage/routing"):
        path.mkdir(parents=True, exist_ok=True)
    shutil.copytree(commands, transition_target / "shared/ruby/3.4.13/bin")
    (transition_target / "shared/transition-complete").write_text("fixture transition\n")
    before_transition = events.read_text()
    deploy({"RUTAHOY_TEST_ROOT": str(transition_target), "TEST_DB_TABLES": "1"})
    assert (transition_target / "current/.rutahoy-sha").read_text().strip() == first
    assert "/usr/local/sbin/rutahoy-predeploy-backup" in events.read_text()[len(before_transition):]
    before = events.read_text()
    deploy()
    assert events.read_text() == before, "same SHA restarted a service"

    lock = open(target / "shared/deploy.lock", "w")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    assert "Ya hay un despliegue" in deploy(ok=False).stderr
    fcntl.flock(lock, fcntl.LOCK_UN)
    lock.close()
    deploy({"RUTAHOY_TEST_REMOTE": str(base / "missing.git")}, ok=False)
    assert active() == first

    (source / "version.txt").write_text("next\n")
    run(["git", "add", "."], cwd=source)
    run(["git", "commit", "-qm", "update"], cwd=source)
    run(["git", "push", "-q", str(remote), "main"], cwd=source)
    second = sha()
    assert second != first
    before = events.read_text()
    deploy({"TEST_FAIL_ASSETS": "1"}, ok=False)
    assert active() == first and events.read_text() == before
    deploy({"TEST_FAIL_BACKUP": "1"}, ok=False)
    assert active() == first and "rutahoy-maintenance off" in events.read_text()
    deploy({"TEST_FAIL_MIGRATION": "1"}, ok=False)
    assert active() == first and "phase=migrating" in (target / "shared/deploy.state").read_text()
    deploy(ok=False)  # Do not retry a possibly changed schema automatically.
    (target / "shared/deploy.state").unlink()  # Simulated operator inspection.
    deploy({"TEST_FAIL_START": "1"}, ok=False)
    assert "phase=activated" in (target / "shared/deploy.state").read_text()
    assert (target / "previous").resolve() == target / "releases" / first
    assert "rutahoy-maintenance on" in events.read_text()
    (target / "shared/deploy.state").unlink()  # Simulated operator inspection.
    deploy(ok=False)  # Active target is unhealthy; no automatic rollback.
    (target / "current").unlink()
    (target / "current").symlink_to(target / "releases" / first)  # Simulated compatible manual rollback.
    deploy()
    assert active() == second
    assert (target / "previous").resolve() == target / "releases" / first
    assert (target / "releases" / first).exists()
    assert (target / "releases" / second).exists()
    assert (target / "current/public/assets/application-initial.css").exists()
    assert (target / "current/public/assets/application-second.css").exists()
    assert (target / "current/storage/routing/current/region.osrm").read_text() == "persistent map fixture\n"
    print("deploy fixture: clean install, transition backup, same SHA, lock, Git, assets, persistent map, migration, start and retry OK")
