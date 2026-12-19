# Linux Server Monitoring and Alerting with Bash

![Linux](https://img.shields.io/badge/Linux-%23FCC624.svg?style=for-the-badge&logo=linux&logoColor=black)
![Bash Script](https://img.shields.io/badge/bash_script-%23121011.svg?style=for-the-badge&logo=gnu-bash&logoColor=white)

![Architecture Diagram](./architecture.png)

A Bash script that checks CPU, memory, disk, load, and whether key services are running. Thresholds live in a config file, and an alert only goes out after the configured number of checks in a row (3 in my setup) go over the limit, so a quick spike doesn't set it off. It runs from Cron, sends an email and webhook message, and logs every check so I can look back at what happened.

## Features

- **All-in-One Checks**: A single Bash script checks CPU, memory, disk space, load average, and service health in one run.
- **Separate Config File**: Limits are stored in a config file, so you can change them easily without editing the script.
- **No False Alarms**: Sends an alert only after the configured number of checks in a row (3 in my setup) cross the limit, ignoring short spikes.
- **Email & Webhook**: Sends alerts through both email and webhook.
- **Per-Item Recovery Messages**: Each item (CPU, memory, disk, load, or an individual service) gets its own recovery message when it returns to normal, and only after its own alert was sent.
- **Logging & Testing**: Saves every check with a timestamp, and was tested by stopping a service on purpose to confirm the alert works.

## Folder layout

- `script/monitoring.sh` - the monitoring script.
- `config/monitor.conf` - thresholds and service settings.
- `logs/` - logs from script runs and cron.
- `state/` - files that track consecutive bad readings and alert status.
- `.env` - private notification settings; keep its values secret.
- `screenshots/` - screenshots from testing.

## Setup

1. Copy the project onto the machine.
2. Create `.env` with required variable names.
3. Set its permissions: `chmod 600 .env`.
4. Edit `config/monitor.conf` for the machine.
5. Make the script executable: `chmod +x script/monitoring.sh`.

You do not need to create `logs/` or `state/` manually; the script creates them itself.

Check the executable bit after copying; `scp` doesn't always preserve it (this came up during EC2 setup).

## `.env` variables

Example
```env
slack_webhook=<webhookurlfromslack>
gmail_from=<yourusername@email.com>
gmail_to=<recipient@email.com>
gmail_app_pw=<16digitschar>
```

`slack_webhook` is created in the Slack API app settings by enabling Incoming Webhooks in the side menu and copying the URL here.

`gmail_to` can be any email address. I used the same address for both `gmail_from` and `gmail_to` in my setup.

`gmail_app_pw` is a 16-character Google App Password. Paste it here without any spaces.

## `monitor.conf` settings

Example
```bash
# Percentages (0-100)
cpu_threshold=<yourcputhreshold>
mem_threshold=<yourmemthreshold>
disk_threshold=<yourdiskthreshold>

# Plain number (not a percentage)
load_avg_threshold=<yourloadavgthreshold>

# Exact service names as used by systemctl
services=("1stservice" "2ndservice" "3rdservice" "4thservice" "5thservice" "6thservice")

# Checks in a row before alerting
consecutive_checks=<yourconsecutivechecksno>
```

- `cpu_threshold`, `mem_threshold`, and `disk_threshold` are **percent** values.
- `load_avg_threshold` is a **plain number**, not a percent.
- `services` can have as many entries as you like, but each name must be the exact name `systemctl` uses. If a service name isn't installed, the script writes an `ERROR` line to the log.

## Consecutive readings in a row

Count files in `state/` track consecutive bad readings per item. When a check hits the configured `consecutive_checks` count (3 in my setup), the script sends an alert and creates an `.alerted` marker for that item. A recovery message is sent only if that item's `.alerted` marker exists, so temporary spikes that never triggered an alert do not produce a recovery message.

## Cron

This example runs every minute, which is what I used for testing:

```cron
* * * * * /path/to/project/script/monitoring.sh >/dev/null 2>>/path/to/project/logs/cron.log
```

For normal use, I recommend running it every 5 minutes instead:

```cron
*/5 * * * * /path/to/project/script/monitoring.sh >/dev/null 2>>/path/to/project/logs/cron.log
```

Standard output goes to `/dev/null` to avoid routine cron mail/output, while standard error is appended to `cron.log` so failures are easy to check.

## Tested on

- **Local WSL**: Alert and recovery tested. Slack showed a `Recovered: Service 'nginx'` message, as well as a memory recovery message.
- **Ubuntu EC2 instance**: Alert tested using `nginx` as the test service, running every minute with `consecutive_checks=3`. The alert fired on the third run in the log and arrived in both Slack and Gmail.

1. Alert log

![EC2 alert log](./screenshots/ec2-alert-log.png)

2. Slack alert

![Slack alert](./screenshots/slack-alert.png)

3. Gmail alert

![Gmail alert](./screenshots/gmail-alert.png)

## How to test

1. Stop a harmless service (such as `nginx`).
2. Wait for the configured number of consecutive cron runs (3 in my setup).
3. Confirm the alert arrives in both Slack and Gmail.
4. Start the service back up and confirm recovery.

Never stop `cron` or `ssh` as a test.

## Known limits

- If both sends fail on the run that triggers an alert, the `.alerted` marker is still created. There is no retry and no matching recovery.
- If `cron` stops, nothing runs and no alert is sent.
- Logs grow indefinitely; there is no log rotation.
- The load threshold is a flat number, not scaled per CPU core.
- Server logs use UTC; Slack and Gmail display local time.
- Service names can differ between machines.
- The Gmail app password is passed to `curl` on the command line, so another user on the same machine could see it briefly with `ps`.