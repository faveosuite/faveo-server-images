#!/usr/bin/env python3

##---------- Author : Mohammad Asif ----------------------------------------------------------##
##---------- Email : mohammad.asif@faveohelpdesk.com | er.m.asif@gmail.com --------------------##
##---------- Purpose : Backup Faveo Helpdesk running on Docker, upload to an SMB share. -------##
##---------- Tested on : Any Linux distro with python3 + docker installed. --------------------##
##-----Note: Reads faveo-helpdesk-docker-v2/.env for DB/host settings, never modifies it. -----##
##----USAGE: "sudo python3 dockersmb.py" -------------------------------------------------------##
##--------------------------------Prerequisites-----------------------------------------------##
##-- sudo apt update && sudo apt install -y python3 tar smbclient -----------------------------##
##-- (RHEL/Rocky/CentOS: sudo yum install -y python3 tar samba-client) -------------------------##

import datetime
import os
import re
import subprocess
import time

from docker_backup_common import (
    print_banner, log, load_config, resolve_settings,
    mysql_backup, file_system_backup, purge_old_backup,
)

CURRENT_DATE = datetime.datetime.now().strftime("%Y-%m-%d_%H-%M-%S")

# smbclient's directory listing prints each entry as:
#   filename.ext           A   12345  Mon Sep 22 10:00:00 2025
_LS_LINE_RE = re.compile(
    r"^\s*(?P<name>\S.*?\.gz)\s+[ANDHRS]+\s+\d+\s+(?P<mtime>\w{3}\s+\w{3}\s+\d+\s+\d{2}:\d{2}:\d{2}\s+\d{4})\s*$"
)


def _smb_share_path(config):
    remote_dir = getattr(config, "SMB_REMOTE_DIR", "") or ""
    return f"//{config.SMB_SERVER}/{config.SMB_SHARE}", remote_dir.strip("/")


def _run_smbclient(config, command):
    share, remote_dir = _smb_share_path(config)
    full_command = f"cd {remote_dir}; {command}" if remote_dir else command
    return subprocess.run(
        ["smbclient", share, "-U", f"{config.SMB_USER}%{config.SMB_PASS}", "-c", full_command],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True,
    )


def smb_upload(config, files):
    try:
        # Only upload the archives created by this run.
        for local_file in files:
            filename = os.path.basename(local_file)
            result = _run_smbclient(config, f'put "{local_file}" "{filename}"')
            if result.returncode != 0:
                raise RuntimeError(result.stderr or result.stdout)
            log(f"Uploaded {local_file} to smb:{config.SMB_SHARE}/{filename}", config.LOG_FILE)
        return True
    except Exception as e:
        log(f"SMB upload failed: {e}", config.LOG_FILE)
        return False


def smb_purge(config):
    try:
        result = _run_smbclient(config, "ls")
        if result.returncode != 0:
            raise RuntimeError(result.stderr or result.stdout)

        now = time.time()
        for line in result.stdout.splitlines():
            match = _LS_LINE_RE.match(line)
            if not match:
                continue
            filename = match.group("name")
            file_time = time.mktime(time.strptime(match.group("mtime"), "%a %b %d %H:%M:%S %Y"))
            if (now - file_time) > (config.BACKUP_RETENTION * 24 * 60 * 60):
                del_result = _run_smbclient(config, f'del "{filename}"')
                if del_result.returncode == 0:
                    log(f"Deleting old remote backup: {filename}", config.LOG_FILE)
                else:
                    log(f"Could not delete remote backup {filename}: {del_result.stderr}", config.LOG_FILE)
        return True
    except Exception as e:
        log(f"SMB remote purge failed: {e}", config.LOG_FILE)
        return False


def main():
    print_banner()
    config = load_config()
    settings = resolve_settings(config)

    db_file = mysql_backup(settings, config.BACKUP_DIRECTORY, CURRENT_DATE, config.LOG_FILE)
    fs_file = file_system_backup(settings, config, config.BACKUP_DIRECTORY, CURRENT_DATE, config.LOG_FILE)
    uploaded = smb_upload(config, [f for f in (db_file, fs_file) if f])
    remote_purged = smb_purge(config)
    purged = purge_old_backup(config.BACKUP_DIRECTORY, config.LOCAL_BACKUP_RETENTION, config.LOG_FILE)

    if db_file and fs_file and uploaded and remote_purged and purged:
        log("SMB backup completed successfully", config.LOG_FILE)
    else:
        log("SMB backup finished with errors", config.LOG_FILE)
        exit(1)


if __name__ == "__main__":
    main()
