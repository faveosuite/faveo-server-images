#!/usr/bin/env python3

##---------- Author : Mohammad Asif ----------------------------------------------------------##
##---------- Email : mohammad.asif@faveohelpdesk.com | er.m.asif@gmail.com --------------------##
##---------- Purpose : Backup Faveo Helpdesk running on Docker, store locally only. -----------##
##---------- Tested on : Any Linux distro with python3 + docker installed. --------------------##
##-----Note: Reads faveo-helpdesk-docker-v2/.env for DB/host settings, never modifies it. -----##
##----USAGE: "sudo python3 dockerlocal.py" -----------------------------------------------------##
##--------------------------------Prerequisites-----------------------------------------------##
##-- sudo apt update && sudo apt install -y python3 tar   (Docker must already be installed) --##

import datetime

from docker_backup_common import (
    print_banner, log, load_config, resolve_settings,
    mysql_backup, file_system_backup, purge_old_backup,
)

CURRENT_DATE = datetime.datetime.now().strftime("%Y-%m-%d_%H-%M-%S")


def main():
    print_banner()
    config = load_config()
    settings = resolve_settings(config)

    db_file = mysql_backup(settings, config.BACKUP_DIRECTORY, CURRENT_DATE, config.LOG_FILE)
    fs_file = file_system_backup(settings, config, config.BACKUP_DIRECTORY, CURRENT_DATE, config.LOG_FILE)
    purged = purge_old_backup(config.BACKUP_DIRECTORY, config.LOCAL_BACKUP_RETENTION, config.LOG_FILE)

    if db_file and fs_file and purged:
        log("Local backup completed successfully", config.LOG_FILE)
    else:
        log("Local backup finished with errors", config.LOG_FILE)
        exit(1)


if __name__ == "__main__":
    main()
