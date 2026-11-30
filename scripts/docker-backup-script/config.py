##---------- Faveo Docker Backup - Configuration ---------------------------------------------##
##---------- Fill in the paths / credentials below for THIS client's server. -----------------##
##---------- Every docker*.py script reads only the variables it actually needs, so you -------##
##---------- can leave a credential section (FTP / SFTP-SCP / SMB) at its placeholder ----------##
##---------- values if you're not using that script - no need to comment anything out. --------##
##---------- This file is only read by the docker-backup-script scripts, it never -------------##
##---------- touches faveo-helpdesk-docker-v2 or backup-script. -------------------------------##

# =================== Faveo Info (paths) =================== #

# Absolute path to THIS client's faveo-helpdesk-docker-v2 checkout - wherever
# it actually lives on this server (the folder containing docker-compose.yml
# and .env). This is independent of where this backup script folder lives.
PROJECT_DIR = "/path/to/faveo-helpdesk-docker-v2/faveo-helpdesk-docker"

# DOMAINNAME, HOST_ROOT_DIR, MYSQL_DATABASE and MYSQL_ROOT_PASSWORD are read
# automatically from PROJECT_DIR/.env. Only set an override below if you need
# to force a different value than what's in that .env file.
DOMAINNAME_OVERRIDE = ""
HOST_ROOT_DIR_OVERRIDE = ""
MYSQL_DATABASE_OVERRIDE = ""
MYSQL_ROOT_PASSWORD_OVERRIDE = ""

# Name of the MySQL container to run mysqldump against.
# Leave blank to auto-derive as "<DOMAINNAME>-mysql" (matches docker-compose.yml).
MYSQL_CONTAINER = ""

# Extra host paths, relative to PROJECT_DIR, to include in the filesystem
# backup in addition to HOST_ROOT_DIR and storage/ (always included).
# Example: ["ssl_copy", "apache/000-default.conf"]
EXTRA_BACKUP_PATHS = []

# Where local backup archives (filesystem + db dumps) are stored on this host.
BACKUP_DIRECTORY = "/path/to/backup/directory"

# Log file for backup / upload / purge activity.
LOG_FILE = "/path/to/backup/directory/backup.log"

# Local retention, in days. Default 5 minutes (matches backup-script default):
# every run deletes older local backups. If you store backups ONLY locally,
# change this to the number of days to keep, for example 7.
LOCAL_BACKUP_RETENTION = 5 / (24 * 60)

# Remote retention, in days (used by dockerftp.py / dockerscp.py / dockersmb.py).
BACKUP_RETENTION = 7

# =================== FTP Cred (only used by dockerftp.py) =================== #

FTP_HOST = "ftp-hostname"
FTP_PORT = 21
FTP_USER = "ftp-username"
FTP_PASS = "ftp-password"
REMOTE_DIR = "/remote/directory/on/ftp/server"

# =================== SFTP/SCP Cred (only used by dockerscp.py) =================== #

SCP_HOST = "sftp-hostname"
SCP_PORT = 22
SCP_USER = "sftp-username"
SCP_PASS = "sftp-password"
SCP_REMOTE_DIR = "/remote/directory/on/sftp/server"

# =================== SMB Cred (only used by dockersmb.py) =================== #

SMB_SERVER = "smb-server-hostname-or-ip"
SMB_SHARE = "Faveo Backup"
SMB_USER = "smb-username"
SMB_PASS = "smb-password"
SMB_REMOTE_DIR = ""  # optional subfolder inside the share
