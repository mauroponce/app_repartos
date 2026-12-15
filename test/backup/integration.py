#!/usr/bin/env python3
"""Real local age/rclone/PostgreSQL round trip; never uses production databases."""
import fcntl
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[2]
LOCK = open("/tmp/app-repartos-backup-integration.lock", "w")
fcntl.flock(LOCK, fcntl.LOCK_EX | fcntl.LOCK_NB)
for executable in ("docker",):
    if not shutil.which(executable):
        raise SystemExit(f"Missing {executable}; see docs/backups_r2.md")


TOOL_CONTAINER = None
TEST_WORKDIR = None
TOOL_COMMANDS = {"age-keygen", "bin/vps-backup", "bin/vps-restore", "bin/verify-backup", "bin/check-backup", "bin/backup-remote", "bin/merge-queue-database"}


def command(args, env=None, success=True):
    wrapped = bool(TOOL_CONTAINER and args[0] in TOOL_COMMANDS)
    if wrapped:
        forwarded = []
        for key, value in (env or {}).items():
            if key.startswith(("BACKUP_", "AGE_", "RCLONE_", "RESTORE_", "APP_", "VERIFY_", "QUEUE_TRANSITION_")) or key in ("PRIMARY_DATABASE_NAME", "POSTGRES_ADMIN_USER", "PGPASSWORD"):
                forwarded.extend(["-e", f"{key}={value}"])
        args = ["docker", "exec", "-w", "/rails", *forwarded, TOOL_CONTAINER, *args]
    result = subprocess.run(args, cwd=ROOT, env=env, text=True, capture_output=True, timeout=600)
    if wrapped and TEST_WORKDIR:
        subprocess.run(["docker", "exec", TOOL_CONTAINER, "chown", "-R", "1000:1000", str(TEST_WORKDIR)], capture_output=True, check=True)
    if (result.returncode == 0) != success:
        raise AssertionError(f"Unexpected exit for {args[0:2]}: {result.returncode}\n{result.stdout}\n{result.stderr}")
    return result.stdout


alerts = []
class AlertHandler(BaseHTTPRequestHandler):
    def do_POST(self):
        alerts.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args):
        pass


server = HTTPServer(("0.0.0.0", 0), AlertHandler)
thread = threading.Thread(target=server.serve_forever, daemon=True)
thread.start()
with tempfile.TemporaryDirectory(prefix="app-repartos-backup-test-") as temporary:
    work = Path(temporary)
    TEST_WORKDIR = work
    try:
        TOOL_CONTAINER = f"rutahoy-backup-tools-{os.getpid()}"
        command(["docker", "run", "-d", "--name", TOOL_CONTAINER, "--network", "app_repartos_default", "--add-host", "host.docker.internal:host-gateway",
                 "-v", f"{ROOT}:/rails", "-v", f"{work}:{work}", "-v", "/var/run/docker.sock:/var/run/docker.sock",
                 "-w", "/rails", "postgres:18-alpine", "sh", "-c",
                 "apk add --no-cache bash age rclone python3 coreutils util-linux tar curl docker-cli >/dev/null && sleep infinity"])
        for _ in range(60):
            if subprocess.run(["docker", "exec", TOOL_CONTAINER, "sh", "-c", "command -v age && command -v rclone"], capture_output=True).returncode == 0:
                break
            time.sleep(1)
        else:
            raise AssertionError("Backup tools container did not start")
        fixture = command(["docker", "compose", "exec", "-T", "-e", "RAILS_ENV=test", "web", "bin/rails", "runner", "test/backup/fixtures.rb"])
        data = json.loads(fixture.strip().splitlines()[-1])
        command(["age-keygen", "-o", str(work / "recovery-key")])
        (work / "recovery-key").chmod(0o600)
        recipient = command(["age-keygen", "-y", str(work / "recovery-key")]).strip()
        storage, remote, media = work / "storage", work / "remote/production", work / "media"
        remote.mkdir(parents=True)
        media.mkdir()
        for row in data["files"]:
            key = row["key"]
            target = storage / f"files/{key[:2]}/{key[2:4]}/{key}" if row["service"] == "persistent" else media / key
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(row["data"])
        config = work / "rclone.conf"
        config.write_text("[fixture]\ntype = local\n")
        env = {**os.environ, "BACKUP_DIR": str(work / "backups"), "APP_STORAGE_DIR": str(storage),
               "BACKUP_PGHOST": "db", "POSTGRES_ADMIN_USER": "repartos", "PGPASSWORD": "repartos_local",
               "PRIMARY_DATABASE_NAME": data["primary"],
               "AGE_RECIPIENT": recipient, "AGE_IDENTITY_FILE": str(work / "recovery-key"),
               "RCLONE_CONFIG": str(config), "BACKUP_RCLONE_REMOTE": f"fixture:{remote}",
               "BACKUP_MEDIA_REMOTE": f"fixture:{media}", "BACKUP_APP_VERSION": "technical-test-only",
               "BACKUP_KEEP": "1", "BACKUP_ALERT_WEBHOOK": f"http://host.docker.internal:{server.server_port}/"}
        output = command(["bin/vps-backup"], env)
        assert "externo cifrado y verificado" in output
        root = work / "backups"
        state = json.loads((root / "last-external.json").read_text())
        encrypted = root / state["file"]
        assert encrypted.read_bytes().startswith(b"age-encryption.org/v1")
        assert (remote / encrypted.name).read_bytes() == encrypted.read_bytes()
        assert all(path.name.endswith(".tar.age") for path in remote.iterdir())
        assert not list(root.glob(".creating-*"))
        command(["bin/check-backup"], env)
        assert encrypted.name in command(["bin/backup-remote", "list"], env)
        fetched = work / "downloaded.tar.age"
        command(["bin/backup-remote", "fetch", encrypted.name, str(fetched)], env)
        report = command(["bin/verify-backup", str(fetched)], env)
        result = json.loads(report.strip().splitlines()[-1])
        assert result["status"] == "verified" and result["storage"]["blobs"] == 2
        assert result["primary_counts"]["companies"] == 1
        assert result["primary_counts"]["users"] == 1
        command(["bin/vps-restore", str(fetched)], env, success=False)
        # Exercise the separately guarded destructive command ONLY against our
        # one disposable fixture database and temporary storage directory.
        restore_env = {**env, "RESTORE_MAINTENANCE": "1", "RESTORE_TEST_MODE": "1", "RESTORE_CONFIRM": data["primary"], "RESTORE_STORAGE_SERVICE": "persistent", "APP_OWNER": "1000:1000"}
        command(["bin/vps-restore", str(fetched)], restore_env)
        assert len(list(storage.rglob("*backupfixture*"))) == 2
        legacy_target = "app_repartos_backup_legacy_test"
        command(["docker", "compose", "exec", "-T", "db", "createdb", "-U", "repartos", legacy_target])
        command(["docker", "compose", "exec", "-T", "db", "psql", "-X", "-U", "repartos", "-d", legacy_target, "-v", "ON_ERROR_STOP=1", "-c", "CREATE TABLE preserved_old_data (id integer PRIMARY KEY); INSERT INTO preserved_old_data VALUES (1)"])
        command(["bin/vps-restore", str(fetched)], {**restore_env, "PRIMARY_DATABASE_NAME": legacy_target, "RESTORE_CONFIRM": legacy_target}, success=False)
        assert command(["docker", "compose", "exec", "-T", "db", "psql", "-X", "-qAt", "-U", "repartos", "-d", legacy_target, "-c", "SELECT count(*) FROM preserved_old_data"]).strip() == "1"
        recovery_state = command(["docker", "compose", "exec", "-T", "db", "psql", "-X", "-qAt", "-U", "repartos", "-d", data["primary"], "-v", "ON_ERROR_STOP=1", "-c",
                                  "SELECT (SELECT count(*) FROM sessions), (SELECT count(*) FROM driver_locations), (SELECT count(*) FROM users WHERE location_sharing_enabled), (SELECT min(location_consent_version) FROM users), (SELECT count(*) FROM users WHERE location_deactivated_at IS NOT NULL)"])
        assert recovery_state.strip() == "0|0|0|2|1", recovery_state
        prepared = work / "prepared"
        command(["bin/backup-remote", "prepare", str(fetched), str(prepared)], env)
        assert (prepared / "primary.dump").exists()
        assert not (prepared / "queue.dump").exists()
        legacy, upgraded = work / "legacy-v1", work / "upgraded-v2"
        legacy.mkdir(mode=0o700)
        upgraded.mkdir(mode=0o700)
        for name in ("primary.dump", "files.tar.gz"):
            shutil.copyfile(prepared / name, legacy / name)
        shutil.copyfile(prepared / "primary.dump", legacy / "queue.dump")
        (legacy / "manifest.txt").write_text("App Repartos backup v1\n")
        names = ["primary.dump", "queue.dump", "files.tar.gz", "manifest.txt"]
        (legacy / "SHA256SUMS").write_text("".join(f"{hashlib.sha256((legacy / name).read_bytes()).hexdigest()}  {name}\n" for name in names))
        command(["bin/verify-backup", "--upgrade-legacy", str(legacy), str(upgraded)], env)
        assert json.loads((upgraded / "manifest.json").read_text())["format"] == 2
        damaged = work / "damaged.tar.age"
        content = bytearray(fetched.read_bytes())
        content[-1] ^= 1
        damaged.write_bytes(content)
        command(["bin/verify-backup", str(damaged)], env, success=False)
        assert not list(root.glob(".restore-*"))
        local_file = next(storage.rglob("abcdbackupfixturelocal001"))
        original = local_file.read_bytes()
        local_file.unlink()
        count = len(list(remote.iterdir()))
        command(["bin/vps-backup"], env, success=False)
        assert len(list(remote.iterdir())) == count
        assert json.loads((root / "last-run.json").read_text())["status"] == "failed"
        command(["bin/check-backup"], env, success=False)
        local_file.write_bytes(original)
        failed_env = {**env, "BACKUP_RCLONE_REMOTE": "missing-remote:private/production"}
        command(["bin/vps-backup"], failed_env, success=False)
        assert json.loads((root / "last-external.json").read_text())["file"] == encrypted.name
        command(["bin/vps-backup"], {**env, "AGE_RECIPIENT": "invalid-recipient"}, success=False)
        assert json.loads((root / "last-run.json").read_text())["stage"] == "encryption"
        command(["bin/vps-backup"], {**env, "BACKUP_MIN_FREE_BYTES": "999999999999999"}, success=False)
        assert json.loads((root / "last-run.json").read_text())["stage"] == "space"
        old = remote / "backup-20200101T000000Z-000000000000.tar.age"
        shutil.copyfile(fetched, old)
        os.utime(old, (time.time() - 40 * 86400,) * 2)
        untouched = remote.parent / "unrelated.tar.age"
        untouched.write_text("unrelated prefix")
        command(["bin/vps-backup"], env)
        assert not old.exists() and untouched.exists()
        assert len(list(root.glob("backup-*.tar.age"))) == 1
        stale = json.loads((root / "last-external.json").read_text())
        missing = work / "temporarily-missing.tar.age"
        (remote / stale["file"]).rename(missing)
        command(["bin/check-backup"], env, success=False)
        missing.rename(remote / stale["file"])
        stale["at"] = "2020-01-01T00:00:00+00:00"
        (root / "last-external.json").write_text(json.dumps(stale))
        command(["bin/check-backup"], env, success=False)
        assert alerts and all(set(row) == {"application", "status", "action", "stage", "at"} for row in alerts)
        target_db = "app_repartos_backup_target_test"
        command(["docker", "compose", "exec", "-T", "db", "createdb", "-U", "repartos", "-T", data["primary"], target_db])
        command(["docker", "compose", "exec", "-T", "db", "psql", "-X", "-U", "repartos", "-d", data["primary"], "-v", "ON_ERROR_STOP=1", "-c",
                 "WITH job AS (INSERT INTO solid_queue_jobs(queue_name,class_name,arguments,priority,created_at,updated_at) VALUES('default','TransitionFixtureJob','{}',0,now(),now()) RETURNING id) INSERT INTO solid_queue_ready_executions(job_id,queue_name,priority,created_at) SELECT id,'default',0,now() FROM job"])
        command(["docker", "compose", "exec", "-T", "db", "psql", "-X", "-U", "repartos", "-d", data["primary"], "-v", "ON_ERROR_STOP=1", "-c",
                 "SELECT setval(pg_get_serial_sequence('solid_queue_jobs','id'), 1000, true)"])
        transition_root = work / "transition-shared"
        transition_root.mkdir()
        transition_env = {**env, "QUEUE_TRANSITION_TEST_MODE": "1", "QUEUE_TRANSITION_ROOT": str(transition_root),
                          "QUEUE_TRANSITION_PRIMARY": target_db, "QUEUE_TRANSITION_SOURCE": data["primary"]}
        command(["bin/merge-queue-database", "merge-app_repartos_production_queue"], transition_env)
        assert (transition_root / "transition-complete").exists()
        command(["bin/merge-queue-database", "merge-app_repartos_production_queue"], transition_env, success=False)
        target_jobs = command(["docker", "compose", "exec", "-T", "db", "psql", "-X", "-qAt", "-U", "repartos", "-d", target_db, "-c",
                               "SELECT (SELECT count(*) FROM solid_queue_jobs), (SELECT count(*) FROM solid_queue_ready_executions), (SELECT last_value FROM solid_queue_jobs_id_seq)"])
        assert target_jobs.strip() == "1|1|1000", target_jobs
        assert any(path.name.startswith("queue-transition-") for path in remote.iterdir())
        assert not list(root.glob(".creating-*")) and not list(root.glob(".restore-*"))
        print(json.dumps({"status": "passed", "encryption": "real-age", "remote": "rclone-local-fixture (not R2)",
                          "database_restore": "one isolated PostgreSQL 18 database", "blobs_verified": 2,
                          "checks": ["round-trip", "catalog-and-files", "restore-guards", "guarded-restore-on-disposable-targets", "restore-revokes-sessions-and-gps", "legacy-v1-recovery", "queue-transition-no-duplicates", "corruption", "missing-file", "failed-upload", "encryption-failure", "space", "missing-remote", "staleness", "retention", "webhook", "temporary-cleanup"]}))
    finally:
        server.shutdown()
        if TOOL_CONTAINER:
            subprocess.run(["docker", "rm", "-f", TOOL_CONTAINER], capture_output=True)
        for database in ("app_repartos_backup_test", "app_repartos_backup_target_test", "app_repartos_backup_legacy_test"):
            subprocess.run(["docker", "compose", "exec", "-T", "db", "dropdb", "-U", "repartos", "--if-exists", "--force", database], cwd=ROOT, capture_output=True)
