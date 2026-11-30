#!/usr/bin/env python3

##---------- Author : Mohammad Asif ----------------------------------------------------------##
##---------- Email : mohammad.asif@faveohelpdesk.com | er.m.asif@gmail.com --------------------##
##---------- Purpose : Shared backup helpers for Faveo Helpdesk running on Docker.-------------##
##---------- Tested on : Any Linux distro with python3 + docker installed. --------------------##
##----NOTE: This module is imported by dockerlocal.py / dockerftp.py / dockerscp.py / --------##
##---------- dockersmb.py, it is not meant to be run directly. --------------------------------##

import os
import re
import shutil
import subprocess
import time


# ---------------- BANNER ---------------- #

def center(text):
    term_width = shutil.get_terminal_size().columns
    padding = max((term_width - len(text)) // 2, 0)
    return ' ' * padding + text


def print_banner():
    blue = '\033[94m'
    reset = '\033[0m'
    print(center(blue + "FAVEO DOCKER BACKUP") + reset)


# ---------------- LOGGING ---------------- #

def log(message, log_file):
    os.makedirs(os.path.dirname(log_file), exist_ok=True)
    stamp = time.strftime('%Y-%m-%d %H:%M:%S')
    line = f"[{stamp}] {message}"
    print(line)
    with open(log_file, "a") as f:
        f.write(line + "\n")


# ---------------- .env RESOLUTION ---------------- #

def load_env_file(env_path):
    """Read a docker-compose style .env file (KEY=VALUE) without modifying it."""
    values = {}
    if not os.path.isfile(env_path):
        return values
    with open(env_path) as f:
        for raw_line in f:
            line = raw_line.strip()
            if not line or line.startswith('#') or '=' not in line:
                continue
            key, _, value = line.partition('=')
            values[key.strip()] = value.strip().strip('"').strip("'")
    return values


def resolve_settings(config):
    """
    Merge values from the Faveo docker project's .env with any explicit
    overrides set in config.py. config.py overrides always win.
    """
    project_dir = config.PROJECT_DIR
    env = load_env_file(os.path.join(project_dir, ".env"))

    def pick(key, override_attr):
        override = getattr(config, override_attr, "") or ""
        return override if override else env.get(key, "")

    domainname = pick("DOMAINNAME", "DOMAINNAME_OVERRIDE")
    host_root_dir = pick("HOST_ROOT_DIR", "HOST_ROOT_DIR_OVERRIDE")
    mysql_database = pick("MYSQL_DATABASE", "MYSQL_DATABASE_OVERRIDE")
    mysql_root_password = pick("MYSQL_ROOT_PASSWORD", "MYSQL_ROOT_PASSWORD_OVERRIDE")

    mysql_container = getattr(config, "MYSQL_CONTAINER", "") or f"{domainname}-mysql"

    settings = {
        "DOMAINNAME": domainname,
        "HOST_ROOT_DIR": host_root_dir,
        "MYSQL_DATABASE": mysql_database,
        "MYSQL_ROOT_PASSWORD": mysql_root_password,
        "MYSQL_CONTAINER": mysql_container,
    }

    missing = [k for k, v in settings.items() if not v]
    if missing:
        raise RuntimeError(
            "Could not resolve required setting(s) "
            f"{missing} from {project_dir}/.env. Either populate that .env "
            "(recommended, faveo-helpdesk-docker-v2 is left untouched by this "
            "backup script) or set the matching *_OVERRIDE / MYSQL_CONTAINER "
            "value in config.py."
        )

    return settings


# ---------------- DOCKER HELPERS ---------------- #

def container_is_running(container_name):
    try:
        out = subprocess.run(
            ["docker", "inspect", "-f", "{{.State.Running}}", container_name],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True, universal_newlines=True,
        )
        return out.stdout.strip() == "true"
    except subprocess.CalledProcessError:
        return False


# ---------------- MYSQL BACKUP (via docker exec) ---------------- #

def mysql_backup(settings, backup_directory, current_date, log_file):
    container = settings["MYSQL_CONTAINER"]
    database = settings["MYSQL_DATABASE"]

    if not container_is_running(container):
        log(f"MySQL backup failed: container '{container}' is not running", log_file)
        return None

    try:
        os.makedirs(backup_directory, exist_ok=True)
        dump_file = os.path.join(backup_directory, f"{database}-db-{current_date}.sql.gz")

        # MYSQL_PWD is passed as a container-side env var (via -e) instead of
        # on the command line so the root password never shows up in `docker
        # exec`/`ps` process listings on the host.
        dump_cmd = ["docker", "exec", "-e", f"MYSQL_PWD={settings['MYSQL_ROOT_PASSWORD']}",
                    container, "mysqldump", "-u", "root", database]

        with open(dump_file, "wb") as out_f:
            dump_proc = subprocess.Popen(dump_cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            gzip_proc = subprocess.Popen(["gzip"], stdin=dump_proc.stdout, stdout=out_f)
            dump_proc.stdout.close()
            gzip_proc.communicate()
            # read stderr directly: calling communicate() after closing stdout
            # fails on Python 3.6 (RHEL/Alma/Rocky 8) with "Invalid file object".
            dump_err = dump_proc.stderr.read()
            dump_proc.wait()

        if dump_proc.returncode != 0 or gzip_proc.returncode != 0:
            os.remove(dump_file) if os.path.exists(dump_file) else None
            raise RuntimeError(dump_err.decode(errors="replace") if dump_err else "mysqldump/gzip failed")

        log(f"MySQL backup created: {dump_file}", log_file)
        return dump_file

    except Exception as e:
        log(f"MySQL backup failed: {e}", log_file)
        return None


# ---------------- FILESYSTEM BACKUP (host bind-mounts) ---------------- #

def file_system_backup(settings, config, backup_directory, current_date, log_file):
    """
    Faveo docker mounts the app code (HOST_ROOT_DIR) and the storage/ folder
    straight from the host (see docker-compose.yml), so the full filesystem
    backup (app + storage) is a plain host-side tar of those paths, no
    container access required.
    """
    project_dir = config.PROJECT_DIR
    domainname = settings["DOMAINNAME"]

    relative_paths = [settings["HOST_ROOT_DIR"], "storage"]
    relative_paths += list(getattr(config, "EXTRA_BACKUP_PATHS", []) or [])

    existing = []
    for rel_path in relative_paths:
        full_path = os.path.join(project_dir, rel_path)
        if os.path.exists(full_path):
            existing.append(rel_path)
        else:
            log(f"Filesystem backup: skipping missing path '{full_path}'", log_file)

    if not existing:
        log("Filesystem backup failed: no valid source paths found", log_file)
        return None

    try:
        os.makedirs(backup_directory, exist_ok=True)
        archive_file = os.path.join(backup_directory, f"{domainname}-filesystem-{current_date}.tar.gz")

        tar_cmd = ["tar", "-czf", archive_file, "-C", project_dir, *existing]
        subprocess.run(tar_cmd, check=True, stderr=subprocess.PIPE)

        log(f"Filesystem backup created: {archive_file}", log_file)
        return archive_file

    except subprocess.CalledProcessError as e:
        stderr = e.stderr.decode(errors="replace") if e.stderr else str(e)
        log(f"Filesystem backup failed: {stderr}", log_file)
        return None
    except Exception as e:
        log(f"Filesystem backup failed: {e}", log_file)
        return None


# ---------------- LOCAL RETENTION ---------------- #

def purge_old_backup(backup_directory, retention_days, log_file, suffixes=(".gz",)):
    try:
        now = time.time()
        deleted = 0
        for entry in os.listdir(backup_directory):
            if not entry.endswith(suffixes):
                continue
            path = os.path.join(backup_directory, entry)
            if os.path.isfile(path) and os.stat(path).st_mtime < now - retention_days * 86400:
                os.remove(path)
                deleted += 1
                log(f"Deleted old local backup: {entry}", log_file)
        log(f"Local purge complete, {deleted} file(s) deleted (retention {retention_days} day(s))", log_file)
        return True
    except Exception as e:
        log(f"Local purge failed: {e}", log_file)
        return False


# ---------------- CONFIG LOADING ---------------- #

def load_config():
    try:
        import config  # noqa: local config.py next to the scripts
        return config
    except ModuleNotFoundError as e:
        raise SystemExit(
            "config.py not found next to the docker*.py scripts. It should "
            "ship with this folder - if it's missing, restore it and fill in "
            "PROJECT_DIR / BACKUP_DIRECTORY (and the relevant FTP/SFTP/SMB "
            "credentials) before running a backup."
        ) from e
