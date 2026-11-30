#!/usr/bin/env python3

##---------- Author : Mohammad Asif ----------------------------------------------------------##
##---------- Email : mohammad.asif@faveohelpdesk.com | er.m.asif@gmail.com --------------------##
##---------- Purpose : Backup Faveo Helpdesk running on Docker, upload to FTP storage. --------##
##---------- Tested on : Any Linux distro with python3 + docker installed. --------------------##
##-----Note: Reads faveo-helpdesk-docker-v2/.env for DB/host settings, never modifies it. -----##
##----USAGE: "sudo python3 dockerftp.py" -------------------------------------------------------##
##--------------------------------Prerequisites-----------------------------------------------##
##-- sudo apt update && sudo apt install -y python3 tar   (Docker must already be installed) --##

import datetime
import os
import time
import ftplib

from docker_backup_common import (
    print_banner, log, load_config, resolve_settings,
    mysql_backup, file_system_backup, purge_old_backup,
)

CURRENT_DATE = datetime.datetime.now().strftime("%Y-%m-%d_%H-%M-%S")


def ftp_upload(config, files):
    try:
        with ftplib.FTP() as ftp:
            ftp.connect(config.FTP_HOST, config.FTP_PORT)
            ftp.login(config.FTP_USER, config.FTP_PASS)
            ftp.cwd(config.REMOTE_DIR)

            # Only upload the archives created by this run.
            for local_file in files:
                filename = os.path.basename(local_file)
                with open(local_file, "rb") as f:
                    ftp.storbinary(f"STOR {filename}", f)
                log(f"Uploaded {local_file} to ftp:{config.REMOTE_DIR}/{filename}", config.LOG_FILE)

            now = time.time()
            for filename in ftp.nlst():
                if not filename.endswith(".gz"):
                    continue
                file_time = ftp.sendcmd("MDTM " + filename)
                file_timestamp = time.mktime(time.strptime(file_time[4:].strip(), "%Y%m%d%H%M%S"))
                if (now - file_timestamp) > (config.BACKUP_RETENTION * 24 * 60 * 60):
                    log(f"Deleting old remote backup: {filename}", config.LOG_FILE)
                    ftp.delete(filename)
        return True
    except Exception as e:
        log(f"FTP upload failed: {e}", config.LOG_FILE)
        return False


def main():
    print_banner()
    config = load_config()
    settings = resolve_settings(config)

    db_file = mysql_backup(settings, config.BACKUP_DIRECTORY, CURRENT_DATE, config.LOG_FILE)
    fs_file = file_system_backup(settings, config, config.BACKUP_DIRECTORY, CURRENT_DATE, config.LOG_FILE)
    uploaded = ftp_upload(config, [f for f in (db_file, fs_file) if f])
    purged = purge_old_backup(config.BACKUP_DIRECTORY, config.LOCAL_BACKUP_RETENTION, config.LOG_FILE)

    if db_file and fs_file and uploaded and purged:
        log("FTP backup completed successfully", config.LOG_FILE)
    else:
        log("FTP backup finished with errors", config.LOG_FILE)
        exit(1)


if __name__ == "__main__":
    main()
