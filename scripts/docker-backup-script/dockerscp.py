#!/usr/bin/env python3

##---------- Author : Mohammad Asif ----------------------------------------------------------##
##---------- Email : mohammad.asif@faveohelpdesk.com | er.m.asif@gmail.com --------------------##
##---------- Purpose : Backup Faveo Helpdesk running on Docker, upload via SFTP/SCP. ----------##
##---------- Tested on : Any Linux distro with python3 + docker installed. --------------------##
##-----Note: Reads faveo-helpdesk-docker-v2/.env for DB/host settings, never modifies it. -----##
##----USAGE: "sudo python3 dockerscp.py" -------------------------------------------------------##
##--------------------------------Prerequisites-----------------------------------------------##
##-- sudo apt update && sudo apt install -y python3 tar && sudo pip3 install paramiko ---------##

import datetime
import os
import time

import paramiko

from docker_backup_common import (
    print_banner, log, load_config, resolve_settings,
    mysql_backup, file_system_backup, purge_old_backup,
)

CURRENT_DATE = datetime.datetime.now().strftime("%Y-%m-%d_%H-%M-%S")


def scp_upload(config, files):
    try:
        ssh = paramiko.SSHClient()
        ssh.set_missing_host_key_policy(paramiko.AutoAddPolicy())
        ssh.connect(config.SCP_HOST, config.SCP_PORT, config.SCP_USER, config.SCP_PASS)

        sftp = ssh.open_sftp()

        # Only upload the archives created by this run.
        for local_file in files:
            filename = os.path.basename(local_file)
            remote_file = os.path.join(config.SCP_REMOTE_DIR, filename)
            sftp.put(local_file, remote_file)
            log(f"Uploaded {local_file} to {remote_file}", config.LOG_FILE)

        now = time.time()
        sftp.chdir(config.SCP_REMOTE_DIR)
        for filename in sftp.listdir():
            if not filename.endswith(".gz"):
                continue
            file_attr = sftp.stat(filename)
            if (now - file_attr.st_mtime) > (config.BACKUP_RETENTION * 24 * 60 * 60):
                log(f"Deleting old remote backup: {filename}", config.LOG_FILE)
                sftp.remove(filename)

        sftp.close()
        ssh.close()
        return True
    except Exception as e:
        log(f"SFTP/SCP upload failed: {e}", config.LOG_FILE)
        return False


def main():
    print_banner()
    config = load_config()
    settings = resolve_settings(config)

    db_file = mysql_backup(settings, config.BACKUP_DIRECTORY, CURRENT_DATE, config.LOG_FILE)
    fs_file = file_system_backup(settings, config, config.BACKUP_DIRECTORY, CURRENT_DATE, config.LOG_FILE)
    uploaded = scp_upload(config, [f for f in (db_file, fs_file) if f])
    purged = purge_old_backup(config.BACKUP_DIRECTORY, config.LOCAL_BACKUP_RETENTION, config.LOG_FILE)

    if db_file and fs_file and uploaded and purged:
        log("SFTP/SCP backup completed successfully", config.LOG_FILE)
    else:
        log("SFTP/SCP backup finished with errors", config.LOG_FILE)
        exit(1)


if __name__ == "__main__":
    main()
