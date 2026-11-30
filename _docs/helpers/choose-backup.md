---
layout: single
type: docs
permalink: /docs/helpers/choose-backup/
redirect_from:
  - /theme-setup/
last_modified_at: 2026-11-30
last_modified_by: Mohammad_Asif
toc: true
title: Faveo Backup Options Guide
---

<img alt="Backup" src="https://static.thenounproject.com/png/4446671-200.png" width="200" />

---

## Introduction

Welcome to the Faveo Backup Options Guide! Regular backups are essential to safeguard your Faveo application data and ensure quick recovery in case of unexpected events. In this document, we will explore three backup options available for Faveo: the Faveo Backup Script, the UrBackup Tool and, for Faveo running on Docker, the Faveo Docker Backup Script.


## Backup Options:

### 1. Faveo Backup Script

The Faveo Backup Script is a solution maintained by our dedicated DevOps Team. It is specifically designed to streamline the backup process for Faveo on Linux OS. Follow the steps below to create backups using the Faveo Backup Script:

[Faveo Backup Script Guide](/docs/installation/providers/enterprise/backup-script)


### 2. UrBackup Tool

The UrBackup Tool is a third-party backup solution that provides a comprehensive backup and restore framework. While not directly maintained by Faveo, it offers flexibility and advanced features for your backup strategy. Follow the steps below to utilize the UrBackup Tool for Faveo backups:

[UrBackup Tool Guide](/docs/installation/providers/enterprise/backup-tool)


### 3. Faveo Docker Backup Script

Use this if Faveo Helpdesk runs on **Docker**. The Faveo Docker Backup Script is maintained by our DevOps Team. It backs up the Faveo database (from the MySQL container) and the Faveo application and storage folders on a schedule, keeps them on the server and can also upload them to an FTP, SFTP / SCP or Windows (SMB) server:

[Faveo Docker Backup Script Guide](/docs/installation/providers/enterprise/docker-backup-script/)


## Choosing the Right Backup Solution

If Faveo runs on **Docker**, use the Faveo Docker Backup Script. For a standard (non-Docker) Linux installation, the choice between the Faveo Backup Script and the UrBackup Tool depends on your specific needs, preferences, and existing infrastructure. Review the provided guides for each option to make an informed decision.

## Conclusion

We hope this guide helps you establish a robust backup strategy using the Faveo Backup Script, the UrBackup Tool or the Faveo Docker Backup Script. If you have any questions or encounter issues during the implementation, feel free to reach out to our support team for assistance.