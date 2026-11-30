#!/bin/bash
##---------- Author : Mohammad Asif ----------------------------------------------------------##
##---------- Email : mohammad.asif@faveohelpdesk.com | er.m.asif@gmail.com --------------------##
##---------- Purpose : Set up (or remove) the cron job for the Faveo Docker backup scripts. ---##
##---------- Tested on : Any Linux distro with bash + cron installed. -------------------------##
##----USAGE: "sudo /bin/bash cron.sh" ----------------------------------------------------------##

red=$(tput setaf 1)
green=$(tput setaf 2)
yellow=$(tput setaf 11)
blue=$(tput setaf 14)
reset=$(tput sgr0)

echo -e "$blue Faveo Docker Backup - Cron Setup $reset"
echo -e " "

if readlink /proc/$$/exe | grep -q "dash"; then
	echo -e "$red This installer needs to be run with 'bash', not 'sh'. $reset"
	exit 1
fi

if [[ $EUID -ne 0 ]]; then
   echo -e "$red This script must be run as root (or via sudo). $reset"
   exit 1
fi

function add_or_remove_cron() {
	echo -e "$yellow Do you want to add or remove the cron job? Enter 'add' or 'remove': $reset"
	read -r choice
	echo -e " "

	if [[ "$choice" == "add" ]]; then
		echo -e "$yellow Have you filled in your paths and credentials in config.py? Enter 'yes' or 'no': $reset"
		read -r confirmation

		if [[ "$confirmation" == "no" ]]; then
			echo -e "$red Please fill in config.py (PROJECT_DIR, BACKUP_DIRECTORY, and the relevant credentials) and re-run this script. $reset"
			return
		fi

		echo -e "$yellow Enter the directory path for the scripts (use 'pwd' from inside this cloned directory): $reset"
		read -r script_dir

		if [[ ! -f "$script_dir/config.py" ]]; then
			echo -e "$red config.py not found in $script_dir - aborting. $reset"
			return
		fi

		echo -e "$yellow Select the cron interval: $reset"
		echo -e "$yellow 1. Daily $reset"
		echo -e "$yellow 2. Weekly (runs every Sunday, edit interval_choice below to change) $reset"
		echo -e "$yellow 3. Monthly (runs on the 1st of the month, edit interval_choice below to change) $reset"
		read -r interval_choice

		if [ "$interval_choice" = "1" ]; then
			interval="* * *"
		elif [ "$interval_choice" = "2" ]; then
			interval="* * 0"
		elif [ "$interval_choice" = "3" ]; then
			interval="1 * *"
		else
			echo -e "$red Invalid selection. Please select a valid option. $reset"
			return
		fi

		echo -e "$yellow Enter the time of day to run the cron job (24-hour format, e.g. 23:30) or press Enter for midnight: $reset"
		read -r time_input

		if [ -z "$time_input" ]; then
			cron_time="0 0"
		else
			if [[ "$time_input" =~ ^([01]?[0-9]|2[0-3]):([0-5][0-9])$ ]]; then
				cron_time="${BASH_REMATCH[2]} ${BASH_REMATCH[1]}"
			else
				echo -e "$red Invalid time format. Please enter the time in 24-hour format, e.g. 23:30 $reset"
				return
			fi
		fi

		function pick_method {
			echo -e "$yellow Do you want to store the backup Locally or upload to Remote storage? Please select (A) for Remote and (B) for Local: $reset"
			read -p "$yellow Option (Remote:A / Local:B) $reset" REPLY

			if [[ $REPLY = @(A|a) ]]; then
				echo -e "$yellow Select the remote method - SCP/SFTP:C, FTP:D, SMB:E $reset"
				read -p "$yellow (C/D/E) $reset" REPLY1
				case "$REPLY1" in
					[Cc]) script_name="dockerscp.py" ;;
					[Dd]) script_name="dockerftp.py" ;;
					[Ee]) script_name="dockersmb.py" ;;
					*)
						echo -e "$red Invalid choice. Please enter 'C', 'D' or 'E'. $reset"
						pick_method
						return ;;
				esac
			elif [[ $REPLY = @(B|b) ]]; then
				script_name="dockerlocal.py"
			else
				echo -e "$red Invalid choice. Please enter 'A' or 'B'. $reset"
				pick_method
				return
			fi

			(crontab -l 2>/dev/null | grep -v "$script_dir/dockerlocal.py" | grep -v "$script_dir/dockerftp.py" | grep -v "$script_dir/dockerscp.py" | grep -v "$script_dir/dockersmb.py"; \
			 echo "${cron_time} ${interval} cd ${script_dir} && python3 ${script_dir}/${script_name} >> ${script_dir}/backup.log 2>&1") | crontab -
			echo -e "$green Cron job set up successfully for ${script_name}. $reset"
		}
		pick_method

	elif [[ "$choice" == "remove" ]]; then
		crontab -l 2>/dev/null | grep -v "dockerlocal.py" | grep -v "dockerftp.py" | grep -v "dockerscp.py" | grep -v "dockersmb.py" | crontab -
		echo -e "$green Cron job removed! $reset"
	else
		echo -e "$red Invalid choice. Please enter 'add' or 'remove'. $reset"
		add_or_remove_cron
	fi
}

add_or_remove_cron
